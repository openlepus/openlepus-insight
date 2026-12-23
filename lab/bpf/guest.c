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

int diag_open(int v6);
int diag_next(int fd);
int diag_port(int remote);
int diag_valid(void);
uint64_t diag_cookie(void);
uint64_t diag_received(void);
uint64_t unaccounted(uint64_t previous, uint64_t observed);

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
static int collect(void *ctx, void *data, size_t size) {
    (void)ctx;
    REQUIRE(size == sizeof(struct sample) && seen < 2);
    result[seen++] = *(struct sample *)data;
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

static void exercise(struct ring_buffer *ring, int port, int with_snapshot) {
    pid_t client;
    struct sample baseline = {0};
    transfer(port, &client, with_snapshot ? &baseline : NULL);
    for (int n = 0; n < 20 && seen < 2; n++)
        REQUIRE(ring_buffer__poll(ring, 100) >= 0);
    REQUIRE(seen == 2);
    REQUIRE((result[0].port == port) != (result[1].port == port));
    for (int i = 0; i < seen; i++) {
        struct sample s = result[i];
        int server = s.port == port;
        printf("event port=%u peer=%u pid=%u cookie=%llu tx=%llu rx=%llu\n", s.port, s.peer,
               s.pid, s.cookie, s.acked, s.received);
        REQUIRE(s.pid == (unsigned)(server ? getpid() : client));
        REQUIRE(s.port && s.peer && s.port == result[1 - i].peer &&
                s.peer == result[1 - i].port);
        // Both peers in this fixture exchange FIN. Only the active end sent
        // the initial SYN counted by bytes_acked. Do not apply to resets.
        s.received -= 1;
        s.acked -= server ? 1 : 2;
        REQUIRE(s.acked == (server ? 2048 : 4096));
        uint64_t previous = 0;
        if (with_snapshot && server) {
            REQUIRE(s.cookie == baseline.cookie);
            REQUIRE(baseline.received == 1024);
            previous = baseline.received;
        }
        uint64_t tail = unaccounted(previous, s.received);
        REQUIRE(previous + tail == (server ? 4096 : 2048));
        REQUIRE(unaccounted(s.received, s.received) == 0);
        REQUIRE(unaccounted(s.received, previous) == 0);
    }
}

static void restricted_load(void) {
    struct __user_cap_header_struct header = {.version = _LINUX_CAPABILITY_VERSION_3};
    struct __user_cap_data_struct caps[2] = {0};
    caps[1].effective = caps[1].permitted = (1U << (CAP_BPF - 32)) | (1U << (CAP_PERFMON - 32));
    REQUIRE(syscall(SYS_capset, &header, caps) == 0);
    struct trace_bpf *probe = trace_bpf__open_and_load();
    REQUIRE(probe != NULL);
    int rc = trace_bpf__attach(probe);
    REQUIRE(!rc || rc == -EACCES || rc == -EPERM);
    printf("CAP_BPF + CAP_PERFMON attach rc=%d\n", rc);
    trace_bpf__destroy(probe);
}

static void check_loss(void) {
    struct trace_bpf *probe = trace_bpf__open();
    REQUIRE(probe != NULL);
    REQUIRE(bpf_map__set_max_entries(probe->maps.owners, 1) == 0);
    REQUIRE(trace_bpf__load(probe) == 0);
    REQUIRE(trace_bpf__attach(probe) == 0);
    pid_t client;
    transfer(18082, &client, NULL);
    REQUIRE(probe->bss->dropped == 1);
    trace_bpf__destroy(probe);
    puts("one rejected owner tracked");
}

int main(void) {
    if (getpid() != 1 || access("/insight-lab", F_OK))
        return 2;
    setbuf(stdout, NULL);
    setup();
    // Force CO-RE to resolve against an unavailable target, even on a BTF kernel.
    struct bpf_object_open_opts opts = {
        .sz = sizeof(opts), .btf_custom_path = "/missing-target.btf"};
    struct trace_bpf *missing = trace_bpf__open_opts(&opts);
    REQUIRE(missing != NULL);
    REQUIRE(trace_bpf__load(missing) == -ENOENT);
    trace_bpf__destroy(missing);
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
    struct trace_bpf *probe = trace_bpf__open_and_load();
    REQUIRE(probe != NULL);
    REQUIRE(trace_bpf__attach(probe) == 0);
    struct ring_buffer *ring =
        ring_buffer__new(bpf_map__fd(probe->maps.events), collect, NULL, NULL);
    REQUIRE(ring != NULL);
    exercise(ring, 18080, 1);
    exercise(ring, 18081, 0);
    printf("established=%llu dropped=%llu\n", probe->bss->established, probe->bss->dropped);
    REQUIRE(probe->bss->established == 4 && !probe->bss->dropped);
    ring_buffer__free(ring);
    trace_bpf__destroy(probe);
    check_loss();
    puts("INSIGHT_LAB_PASS");
    reboot(RB_POWER_OFF);
    return 0;
}
