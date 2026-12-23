// Linux ABI adapters. Single-threaded cursors, reset on each dump.
#define _GNU_SOURCE
#include "moonbit.h"
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <linux/inet_diag.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tcp.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

int64_t mono_ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
int64_t peak_kib(void) {
    struct rusage r;
    getrusage(RUSAGE_SELF, &r);
    return r.ru_maxrss;
}
void pause_ms(int ms) {
    struct timespec t = {ms / 1000, (ms % 1000) * 1000000L};
    while (nanosleep(&t, &t) && errno == EINTR) {
    }
}
static moonbit_bytes_t copy_text(const char *s) {
    int n = strlen(s);
    moonbit_bytes_t b = moonbit_make_bytes_raw(n);
    memcpy(b, s, n);
    return b;
}
static union {
    struct nlmsghdr hdr;
    char data[65536];
} buf;
static int pos, len;
static struct inet_diag_msg row;
static struct tcp_info info;
static int valid;
int diag_open(int v6) {
    int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_SOCK_DIAG);
    if (fd < 0)
        return -errno;
    struct timeval timeout = {3, 0};
    struct sockaddr_nl kernel = {.nl_family = AF_NETLINK};
    struct {
        struct nlmsghdr h;
        struct inet_diag_req_v2 req;
    } msg = {.h = {.nlmsg_len = sizeof(msg),
                   .nlmsg_type = SOCK_DIAG_BY_FAMILY,
                   .nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP,
                   .nlmsg_seq = 1},
             .req = {.sdiag_family = v6 ? AF_INET6 : AF_INET,
                     .sdiag_protocol = IPPROTO_TCP,
                     .idiag_ext = 1 << (INET_DIAG_INFO - 1),
                     .idiag_states = (1u << 1) | (1u << 10)}};
    pos = len = 0;
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) ||
        sendto(fd, &msg, sizeof(msg), 0, (void *)&kernel, sizeof(kernel)) < 0) {
        int e = errno;
        close(fd);
        return -e;
    }
    return fd;
}
int diag_next(int fd) {
    for (;;) {
        if (pos == len) {
            struct sockaddr_nl peer = {0};
            socklen_t size = sizeof(peer);
            do
                len = recvfrom(fd, buf.data, sizeof(buf.data), MSG_TRUNC,
                               (void *)&peer, &size);
            while (len < 0 && errno == EINTR);
            if (len < 0)
                return -errno;
            if (!len || len > (int)sizeof(buf.data) || peer.nl_pid)
                return -EPROTO;
            pos = 0;
        }
        struct nlmsghdr *h = (void *)(buf.data + pos);
        if (!NLMSG_OK(h, len - pos) || h->nlmsg_seq != 1)
            return -EPROTO;
        pos += NLMSG_ALIGN(h->nlmsg_len);
        if (pos > len)
            return -EPROTO;
        if (h->nlmsg_flags & NLM_F_DUMP_INTR)
            return -EINTR;
        if (h->nlmsg_type == NLMSG_ERROR || h->nlmsg_type == NLMSG_DONE) {
            int rc = 0;
            if (h->nlmsg_len >= NLMSG_LENGTH(sizeof(rc)))
                memcpy(&rc, NLMSG_DATA(h), sizeof(rc));
            return rc < 0 ? rc : (h->nlmsg_type == NLMSG_DONE ? 0 : -EPROTO);
        }
        if (h->nlmsg_type != SOCK_DIAG_BY_FAMILY ||
            h->nlmsg_len < NLMSG_LENGTH(sizeof(row)))
            return -EPROTO;
        memcpy(&row, NLMSG_DATA(h), sizeof(row));
        int left = h->nlmsg_len - NLMSG_LENGTH(sizeof(row));
        valid = 0;
        for (struct rtattr *a = (void *)((char *)NLMSG_DATA(h) + sizeof(row));
             RTA_OK(a, left); a = RTA_NEXT(a, left)) {
            if (a->rta_type == INET_DIAG_INFO &&
                RTA_PAYLOAD(a) >=
                    offsetof(struct tcp_info, tcpi_bytes_received) + 8) {
                memcpy(&info, RTA_DATA(a),
                       RTA_PAYLOAD(a) < sizeof(info) ? RTA_PAYLOAD(a)
                                                     : sizeof(info));
                valid = 1;
            }
        }
        return 1;
    }
}
uint64_t diag_cookie(void) {
    return ((uint64_t)row.id.idiag_cookie[1] << 32) | row.id.idiag_cookie[0];
}
uint64_t diag_inode(void) { return row.idiag_inode; }
int diag_state(void) { return row.idiag_state; }
int diag_valid(void) { return valid; }
uint64_t diag_acked(void) { return valid ? info.tcpi_bytes_acked : 0; }
uint64_t diag_received(void) { return valid ? info.tcpi_bytes_received : 0; }
int diag_port(int remote) {
    return ntohs(remote ? row.id.idiag_dport : row.id.idiag_sport);
}
moonbit_bytes_t diag_addr(int remote) {
    char ip[INET6_ADDRSTRLEN] = "?";
    inet_ntop(row.idiag_family, remote ? row.id.idiag_dst : row.id.idiag_src,
              ip, sizeof(ip));
    return copy_text(ip);
}

static DIR *procdir, *fddir;
static char comm[256];
static uint64_t start;
static int skipped;
int proc_begin(void) {
    skipped = 0;
    procdir = opendir("/proc");
    return procdir ? 0 : -errno;
}
int proc_skipped(void) { return skipped; }
int proc_pid(void) {
    struct dirent *de;
    while ((de = readdir(procdir))) {
        if (de->d_name[0] >= '1' && de->d_name[0] <= '9')
            return atoi(de->d_name);
    }
    closedir(procdir);
    return 0;
}
int proc_open(int pid) {
    char path[64], line[4096];
    snprintf(path, sizeof(path), "/proc/%d/stat", pid);
    FILE *fp = fopen(path, "re");
    if (!fp) {
        skipped++;
        return 0;
    }
    size_t size = fread(line, 1, sizeof(line) - 1, fp);
    fclose(fp);
    line[size] = 0;
    char *a = strchr(line, '('), *b = strrchr(line, ')');
    if (!a || !b || b <= a || b - a > (long)sizeof(comm)) {
        skipped++;
        return 0;
    }
    *b = 0;
    strcpy(comm, a + 1);
    for (char *c = comm; *c; c++)
        if ((unsigned char)*c < 32 || *c == 127)
            *c = '?';
    char *save = NULL, *tok = strtok_r(b + 1, " ", &save);
    for (int i = 3; tok && i < 22; i++)
        tok = strtok_r(NULL, " ", &save);
    if (!tok) {
        skipped++;
        return 0;
    }
    start = strtoull(tok, NULL, 10);
    snprintf(path, sizeof(path), "/proc/%d/fd", pid);
    fddir = opendir(path);
    if (!fddir) {
        skipped++;
        return 0;
    }
    return 1;
}
uint64_t proc_start(void) { return start; }
moonbit_bytes_t proc_name(void) { return copy_text(comm); }
uint64_t proc_socket(void) {
    struct dirent *de;
    while ((de = readdir(fddir))) {
        if (de->d_name[0] == '.')
            continue;
        char target[64];
        ssize_t n =
            readlinkat(dirfd(fddir), de->d_name, target, sizeof(target) - 1);
        if (n < 0) {
            if (errno == EACCES || errno == EPERM)
                skipped++;
            continue;
        }
        target[n] = 0;
        if (!strncmp(target, "socket:[", 8))
            return strtoull(target + 8, NULL, 10);
    }
    closedir(fddir);
    return 0;
}
