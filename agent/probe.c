// One Agent per process. Only the polling thread touches the libbpf ring.
// Never enter the MoonBit runtime on that thread.
#define _GNU_SOURCE
#include "moonbit.h"
#include <arpa/inet.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#ifdef INSIGHT_CROSS
#include "trace.skel.h"
#else
#include "../_build/probe/trace.skel.h"
#endif
#include "bpf/event.h"

#define CAPACITY 65536
static struct trace_bpf *probe;
static struct ring_buffer *ring;
static pthread_t worker;
static int running;
static _Atomic int stopped, poll_error;
static _Atomic uint64_t head, tail, overflow;
static struct sample queue[CAPACITY], current;

uint64_t mono_ns(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

int insight_open(void) {
    struct stat ns;
    if (stat("/proc/self/ns/net", &ns) || access("/sys/kernel/btf/vmlinux", R_OK))
        return -errno;
    probe = trace_bpf__open();
    if (!probe) return -errno;
    probe->bss->target_ns = ns.st_ino;
    return 0;
}
struct bpf_object_skeleton *insight_skel(void) { return probe->skeleton; }
uint64_t insight_failed(void) { return __atomic_load_n(&probe->bss->dropped, __ATOMIC_RELAXED); }
uint64_t insight_lost(void) { return __atomic_load_n(&probe->bss->ring_lost, __ATOMIC_RELAXED) + overflow; }
int insight_error(void) { return poll_error; }

static int enqueue(void *ctx, void *data, size_t size) {
    uint64_t i = head;
    if (size != sizeof(current) || i - tail >= CAPACITY) {
        overflow++;
        return 0;
    }
    memcpy(&queue[i % CAPACITY], data, size);
    head = i + 1;
    return 0;
}

static void *drain(void *arg) {
    while (!stopped) {
        int n = ring_buffer__poll(ring, 50);
        if (n < 0 && n != -EINTR) {
            poll_error = n;
            break;
        }
    }
    return NULL;
}

struct bpf_map *insight_events(void) { return probe->maps.events; }
ring_buffer_sample_fn insight_callback(void) { return enqueue; }
int insight_start(struct ring_buffer *events) {
    ring = events;
    stopped = poll_error = head = tail = overflow = 0;
    int rc = pthread_create(&worker, NULL, drain, NULL);
    running = !rc;
    return -rc;
}

void insight_join(void) {
    stopped = 1;
    if (running) pthread_join(worker, NULL);
}
void insight_destroy(void) {
    trace_bpf__destroy(probe);
    running = 0;
    probe = NULL;
    ring = NULL;
}

int insight_next(uint64_t cutoff) {
    uint64_t i = tail;
    if (i == head || queue[i % CAPACITY].at > cutoff) return 0;
    current = queue[i % CAPACITY];
    tail = i + 1;
    return 1;
}

#define FIELD(n) uint64_t event_##n(void) { return current.n; }
FIELD(cookie) FIELD(acked) FIELD(received) FIELD(birth) FIELD(at) FIELD(end)
FIELD(active) FIELD(tx_fin) FIELD(rx_fin) FIELD(reset) FIELD(terminal)
FIELD(pid) FIELD(start_ns) FIELD(port) FIELD(peer)

moonbit_bytes_t event_text(int which) {
    char addr[INET6_ADDRSTRLEN];
    const char *s = which == 2 ? current.comm :
        inet_ntop(current.family, which ? current.remote : current.local, addr, sizeof(addr));
    if (!s) s = "";
    size_t size = strnlen(s, which == 2 ? sizeof(current.comm) : sizeof(addr));
    moonbit_bytes_t bytes = moonbit_make_bytes_raw(size);
    memcpy(bytes, s, size);
    return bytes;
}
