// Disposable QEMU init. Never load probes or change interfaces on the host.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <bpf/bpf.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/capability.h>
#include <linux/if.h>
#include <stdio.h>
#include <stdint.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include "trace.skel.h"
#include "event.h"
#include <sys/resource.h>
#include <time.h>
#include <signal.h>

int diag_open(int v6);
int diag_next(int fd);
int diag_port(int remote);
int diag_valid(void);
uint64_t diag_cookie(void);
uint64_t diag_received(void);

static void check(int ok, const char *what) {
    if (!ok) {
        printf("FAIL %s errno=%d\n", what, errno);
        if (getpid() == 1)
            reboot(RB_POWER_OFF);
        _exit(1);
    }
}
#define REQUIRE(test) check((test), #test)

static void child_done(pid_t pid) {
    int status;
    REQUIRE(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void load_module(const char *path) {
    int fd = open(path, O_RDONLY);
    if (fd < 0 && errno == ENOENT)
        return; // Built-in diagnostic support
    REQUIRE(fd >= 0);
    REQUIRE(syscall(SYS_finit_module, fd, "", 0) == 0);
    close(fd);
}

static void setup(void) {
    mkdir("/proc", 0755);
    mkdir("/sys", 0755);
    REQUIRE(mount("proc", "/proc", "proc", 0, NULL) == 0);
    REQUIRE(mount("sysfs", "/sys", "sysfs", 0, NULL) == 0);
    REQUIRE(mount("tracefs", "/sys/kernel/tracing", "tracefs", 0, NULL) == 0);
    load_module("/inet_diag.ko");
    load_module("/tcp_diag.ko");
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    struct ifreq ifr = {.ifr_name = "lo", .ifr_flags = IFF_UP};
    REQUIRE(ioctl(fd, SIOCSIFFLAGS, &ifr) == 0);
    close(fd);
}

static struct sample result[2];
static int seen;
static int discarding;
void discard_samples(int enable) { discarding = enable; }
int collect(void *data, uint64_t size) {
    if (discarding) return 0;
    if (size == sizeof(struct sample) && !((struct sample *)data)->terminal) return 0;
    if (size != sizeof(struct sample) || seen >= 2) return -EPROTO;
    result[seen++] = *(struct sample *)data;
    struct sample s = result[seen - 1];
    printf("active=%u tx_fin=%u rx_fin=%u reset=%u family=%u\n",s.active,s.tx_fin,s.rx_fin,s.reset,s.family);
    printf("event port=%u peer=%u pid=%u cookie=%llu tx=%llu rx=%llu\n", s.port, s.peer,
           s.pid, s.cookie, s.acked, s.received);
    return 0;
}

static struct sample snapshot(unsigned port) {
    int fd = diag_open(0);
    REQUIRE(fd >= 0);
    struct sample row = {0};
    int rc;
    while ((rc = diag_next(fd)) > 0) {
        if (diag_port(0) == (int)port && diag_valid()) {
            row.cookie = diag_cookie();
            row.received = diag_received();
        }
    }
    close(fd);
    REQUIRE(rc == 0 && row.cookie);
    return row;
}

static void send_data(int fd, int size) {
    char data[4096] = {0};
    REQUIRE(send(fd, data, size, 0) == size);
}

static void receive_data(int fd, int size) {
    char data[4096];
    REQUIRE(recv(fd, data, size ? size : 1, MSG_WAITALL) == size);
}

static void transfer(int port, pid_t *client_pid, struct sample *baseline) {
    seen = 0;
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr = {.sin_family = AF_INET,
                               .sin_port = htons(port),
                               .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    REQUIRE(bind(listener, (void *)&addr, sizeof(addr)) == 0);
    REQUIRE(listen(listener, 1) == 0);
    pid_t client = fork();
    REQUIRE(client >= 0);
    if (!client) {
        close(listener);
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        REQUIRE(connect(fd, (void *)&addr, sizeof(addr)) == 0);
        send_data(fd, 1024);
        receive_data(fd, 512);
        send_data(fd, 3072);
        receive_data(fd, 1536);
        REQUIRE(shutdown(fd, SHUT_WR) == 0);
        receive_data(fd, 0); // peer EOF
        close(fd);
        _exit(0);
    }
    socklen_t len = sizeof(addr);
    int fd = accept(listener, (void *)&addr, &len);
    REQUIRE(fd >= 0);
    close(listener);
    receive_data(fd, 1024);
    if (baseline)
        *baseline = snapshot(port);
    send_data(fd, 512);
    receive_data(fd, 3072);
    send_data(fd, 1536);
    receive_data(fd, 0);
    close(fd);
    child_done(client);
    *client_pid = client;
}


static struct sample baseline;

int exchange(int port, int snapshot_first) {
    pid_t pid;
    transfer(port, &pid, snapshot_first ? &baseline : NULL);
    return pid;
}

int sample_count(void) { return seen; }
int sample_pid(int i) { return result[i].pid; }
int sample_port(int i) { return result[i].port; }
int sample_peer(int i) { return result[i].peer; }
uint64_t sample_tx(int i) { return result[i].acked; }
uint64_t sample_rx(int i) { return result[i].received; }
uint64_t sample_cookie(int i) { return result[i].cookie; }
uint64_t prior_cookie(void) { return baseline.cookie; }
uint64_t prior_rx(void) { return baseline.received; }

int probe_error(struct trace_bpf *p) { return libbpf_get_error(p); }
struct trace_bpf *probe_open(int missing) {
    struct bpf_object_open_opts opts = {
        .sz = sizeof(opts), .btf_custom_path = "/missing-target.btf"};
    struct trace_bpf *p = trace_bpf__open_opts(missing ? &opts : NULL);
    if (p) {
        struct stat st;
        REQUIRE(stat("/proc/self/ns/net", &st) == 0);
        p->bss->target_ns = st.st_ino;
    }
    return p;
}
void probe_destroy(struct trace_bpf *p) { trace_bpf__destroy(p); }
struct bpf_object_skeleton *probe_skeleton(struct trace_bpf *p) { return p->skeleton; }
struct bpf_map *owner_map(struct trace_bpf *p) { return p->maps.owners; }
struct bpf_map *event_map(struct trace_bpf *p) { return p->maps.events; }
uint64_t dropped(struct trace_bpf *p) { return p->bss->dropped; }
uint64_t ring_lost(struct trace_bpf *p) { return p->bss->ring_lost; }
uint64_t established(struct trace_bpf *p) { return p->bss->established; }

extern int verify(int scenario);
static void run(int scenario) {
    int rc = verify(scenario);
    printf("scenario=%d rc=%d\n", scenario, rc);
    if (scenario == 1)
        printf("CAP_BPF + CAP_PERFMON attach rc=%d\n", rc);
    REQUIRE(!rc || (scenario == 1 && (rc == -EACCES || rc == -EPERM)));
}

static void restricted_load(void) {
    struct __user_cap_header_struct header = {.version = _LINUX_CAPABILITY_VERSION_3};
    struct __user_cap_data_struct caps[2] = {0};
    caps[1].effective = caps[1].permitted = (1U << (CAP_BPF - 32)) | (1U << (CAP_PERFMON - 32));
    REQUIRE(syscall(SYS_capset, &header, caps) == 0);
    run(1);
}

#include "agent_guest.h"
#include <sched.h>

void saturate(void) {
    int listener = fixture_listener(AF_INET, 18300);
    for (int i=0; i<200; i++) short_flow(listener,0);
    close(listener);
}

void other_namespace(void) {
    int child = fork();
    REQUIRE(child >= 0);
    if (!child) {
        REQUIRE(!unshare(CLONE_NEWNET));
        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        struct ifreq ifr = {.ifr_name = "lo", .ifr_flags = IFF_UP};
        REQUIRE(!ioctl(fd, SIOCSIFFLAGS, &ifr));
        int listener = fixture_listener(AF_INET, 18301);
        short_flow(listener,0);
        _exit(0);
    }
    child_done(child);
}

int main(void) {
    if (getpid() != 1 || access("/insight-lab", F_OK))
        return 2;
    setbuf(stdout, NULL);
    setup();
    run(0);
    puts("missing target BTF detected");
    pid_t denied = fork();
    REQUIRE(denied >= 0);
    if (!denied) {
        REQUIRE(setuid(65534) == 0);
        REQUIRE(bpf_map_create(BPF_MAP_TYPE_RINGBUF, NULL, 0, 0, 65536, NULL) < 0 &&
                errno == EPERM);
        _exit(0);
    }
    child_done(denied);
    pid_t limited = fork();
    REQUIRE(limited >= 0);
    if (!limited) {
        restricted_load();
        _exit(0);
    }
    child_done(limited);
    run(2);
    run(3);
    run(4);
    if (!access("/agent", X_OK)) agent_lab();
    puts("INSIGHT_LAB_PASS");
    reboot(RB_POWER_OFF);
    return 0;
}
