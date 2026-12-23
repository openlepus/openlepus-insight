#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_core_read.h>
#include <bpf/bpf_endian.h>
#include "event.h"

struct net { struct { unsigned int inum; } ns; };
struct sock_common {
    struct { long counter; } skc_cookie;
    struct { struct net *net; } skc_net;
    __u16 skc_num, skc_dport, skc_family;
    __u32 skc_rcv_saddr, skc_daddr;
    struct { __u32 words[4]; } skc_v6_rcv_saddr, skc_v6_daddr;
};
struct sock { struct sock_common __sk_common; int sk_err; __u16 sk_protocol; };
struct tcp_sock { __u64 bytes_acked, bytes_received; __u32 snd_una, write_seq; };
struct task_struct { struct task_struct *group_leader; __u64 start_boottime; };
struct pt_regs {
#ifdef __TARGET_ARCH_arm64
    unsigned long regs[31];
#else
    unsigned long di, ax;
#endif
};

struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 32768);
    __type(key, __u64);
    __type(value, struct sample);
} owners SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_RINGBUF);
    __uint(max_entries, 4194304);
} events SEC(".maps");

__u32 target_ns;
__u64 dropped, established, ring_lost;

static __always_inline int local(struct sock *sk) {
    return sk && target_ns && BPF_CORE_READ(sk, __sk_common.skc_net.net, ns.inum) == target_ns;
}

static __always_inline void identify(struct sample *s) {
    struct task_struct *task = (void *)bpf_get_current_task();
    s->pid = bpf_get_current_pid_tgid() >> 32;
    s->start_ns = BPF_CORE_READ(task, group_leader, start_boottime);
    bpf_get_current_comm(s->comm, sizeof(s->comm));
}

static __always_inline void publish(struct sample *s) {
    if (bpf_ringbuf_output(&events, s, sizeof(*s), 0))
        __sync_fetch_and_add(&ring_lost, 1);
}

static __always_inline int connect_start(struct pt_regs *ctx) {
#ifdef __TARGET_ARCH_arm64
    __u64 key = BPF_CORE_READ(ctx, regs[0]);
#else
    __u64 key = BPF_CORE_READ(ctx, di);
#endif
    if (!local((void *)key)) return 0;
    struct sample s = {.active = 1};
    identify(&s);
    if (bpf_map_update_elem(&owners, &key, &s, BPF_ANY))
        __sync_fetch_and_add(&dropped, 1);
    return 0;
}

SEC("kprobe/tcp_v4_connect")
int active(struct pt_regs *ctx) { return connect_start(ctx); }
SEC("kprobe/tcp_v6_connect")
int active6(struct pt_regs *ctx) { return connect_start(ctx); }

SEC("kretprobe/inet_csk_accept")
int passive(struct pt_regs *ctx) {
#ifdef __TARGET_ARCH_arm64
    __u64 key = BPF_CORE_READ(ctx, regs[0]);
#else
    __u64 key = BPF_CORE_READ(ctx, ax);
#endif
    struct sample *s = bpf_map_lookup_elem(&owners, &key);
    if (s && !s->active) identify(s);
    return 0;
}

static __always_inline void endpoints(struct sample *s, struct sock *sk) {
    s->family = BPF_CORE_READ(sk, __sk_common.skc_family);
    s->port = BPF_CORE_READ(sk, __sk_common.skc_num);
    s->peer = bpf_ntohs(BPF_CORE_READ(sk, __sk_common.skc_dport));
    if (s->family == 2) {
        s->local[0] = BPF_CORE_READ(sk, __sk_common.skc_rcv_saddr);
        s->remote[0] = BPF_CORE_READ(sk, __sk_common.skc_daddr);
    } else {
        BPF_CORE_READ_INTO(&s->local, sk, __sk_common.skc_v6_rcv_saddr);
        BPF_CORE_READ_INTO(&s->remote, sk, __sk_common.skc_v6_daddr);
    }
}

SEC("raw_tp/inet_sock_set_state")
int state(struct bpf_raw_tracepoint_args *ctx) {
    __u64 key = ctx->args[0];
    struct sock *sk = (void *)key;
    int old = ctx->args[1], next = ctx->args[2];
    if (!local(sk) || BPF_CORE_READ(sk, sk_protocol) != 6) return 0;
    struct sample *s = bpf_map_lookup_elem(&owners, &key);
    // SYN_RECV children can reach ESTABLISHED before accept returns.
    if (!s && (next == 1 || old == 1)) {
        struct sample fresh = {};
        if (bpf_map_update_elem(&owners, &key, &fresh, BPF_NOEXIST)) {
            __sync_fetch_and_add(&dropped, 1);
            return 0;
        }
        s = bpf_map_lookup_elem(&owners, &key);
    }
    if (!s) return 0;
    if (next == 1) {
        __sync_fetch_and_add(&established, 1);
        s->birth = s->at = bpf_ktime_get_ns();
        s->started = 1;
        endpoints(s, sk);
        publish(s);
    }
    if (old == 1) {
        s->end = bpf_ktime_get_ns();
        if (!s->port || !s->peer) endpoints(s, sk);
        struct tcp_sock *tcp = (void *)sk;
        s->acked = BPF_CORE_READ(tcp, bytes_acked);
        s->received = BPF_CORE_READ(tcp, bytes_received);
    }
    if (next == 4 || next == 9) s->sent_fin = 1;
    if (next == 8 || next == 11 || (old == 5 && next == 7 && !BPF_CORE_READ(sk, sk_err)))
        s->rx_fin = 1;
    if (next == 7 && (old == 1 || BPF_CORE_READ(sk, sk_err))) s->reset = 1;
    return 0;
}

SEC("raw_tp/tcp_destroy_sock")
int finished(struct bpf_raw_tracepoint_args *ctx) {
    __u64 key = ctx->args[0];
    struct sample *s = bpf_map_lookup_elem(&owners, &key);
    if (!s) return 0;
    if (s->end) {
        struct tcp_sock *tcp = (void *)key;
        struct sock *sk = (void *)key;
        s->cookie = BPF_CORE_READ(sk, __sk_common.skc_cookie.counter);
        __u64 tx = BPF_CORE_READ(tcp, bytes_acked), rx = BPF_CORE_READ(tcp, bytes_received);
        // tcp_disconnect can clear the counters before destruction.
        if (tx > s->acked) s->acked = tx;
        if (rx > s->received) s->received = rx;
        s->tx_fin = s->sent_fin && BPF_CORE_READ(tcp, snd_una) == BPF_CORE_READ(tcp, write_seq);
        s->terminal = 1;
        s->at = bpf_ktime_get_ns();
        publish(s);
    }
    bpf_map_delete_elem(&owners, &key);
    return 0;
}
char LICENSE[] SEC("license") = "Dual BSD/GPL";
