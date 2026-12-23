#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_core_read.h>
#include <bpf/bpf_endian.h>
#include "event.h"

// Only the fields accessed by this guest probe. CO-RE resolves their offsets.
struct sock_common {
    struct {
        long counter;
    } skc_cookie;
    __u16 skc_num, skc_dport;
};
struct sock {
    struct sock_common __sk_common;
};
struct tcp_sock {
    __u64 bytes_acked, bytes_received;
};
struct pt_regs {
#ifdef __TARGET_ARCH_arm64
    unsigned long regs[31];
#else
    unsigned long di, ax;
#endif
};

struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 128);
    __type(key, __u64);
    __type(value, struct sample);
} owners SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 65536);
} events SEC(".maps");

__u64 dropped;
__u64 established;

static __always_inline int remember(__u64 key) {
    struct sample owner = {.pid = bpf_get_current_pid_tgid() >> 32};
    if (key && bpf_map_update_elem(&owners, &key, &owner, BPF_ANY))
        __sync_fetch_and_add(&dropped, 1);
    return 0;
}

SEC("kprobe/tcp_v4_connect")
int active(struct pt_regs *ctx) {
#ifdef __TARGET_ARCH_arm64
    return remember(BPF_CORE_READ(ctx, regs[0]));
#else
    return remember(BPF_CORE_READ(ctx, di));
#endif
}

SEC("kretprobe/inet_csk_accept")
int passive(struct pt_regs *ctx) {
#ifdef __TARGET_ARCH_arm64
    return remember(BPF_CORE_READ(ctx, regs[0]));
#else
    return remember(BPF_CORE_READ(ctx, ax));
#endif
}

SEC("raw_tp/inet_sock_set_state")
int state(struct bpf_raw_tracepoint_args *ctx) {
    if (ctx->args[2] == 1) // TCP_ESTABLISHED
        __sync_fetch_and_add(&established, 1);
    // skc_num may already be zero at destruction.
    if (ctx->args[1] == 1) {
        __u64 key = ctx->args[0];
        struct sample *owner = bpf_map_lookup_elem(&owners, &key);
        if (owner) {
            struct sock *sk = (void *)key;
            owner->port = BPF_CORE_READ(sk, __sk_common.skc_num);
            owner->peer = bpf_ntohs(BPF_CORE_READ(sk, __sk_common.skc_dport));
        }
    }
    return 0;
}

SEC("raw_tp/tcp_destroy_sock")
int finished(struct bpf_raw_tracepoint_args *ctx) {
    __u64 key = ctx->args[0];
    struct sample *owner = bpf_map_lookup_elem(&owners, &key);
    if (!owner)
        return 0;
    struct sample *event = bpf_ringbuf_reserve(&events, sizeof(*event), 0);
    if (event) {
        struct sock *sk = (void *)key;
        struct tcp_sock *tcp = (void *)key;
        *event = *owner;
        event->cookie = BPF_CORE_READ(sk, __sk_common.skc_cookie.counter);
        event->acked = BPF_CORE_READ(tcp, bytes_acked);
        event->received = BPF_CORE_READ(tcp, bytes_received);
        bpf_ringbuf_submit(event, 0);
    } else {
        __sync_fetch_and_add(&dropped, 1);
    }
    bpf_map_delete_elem(&owners, &key);
    return 0;
}

char LICENSE[] SEC("license") = "Dual BSD/GPL";
