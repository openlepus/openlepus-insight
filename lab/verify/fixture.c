// Test fixture only. Every network change follows unshare(CLONE_NEWNET).
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
static void deadline(int fd) {
  struct timeval t = {5, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof(t));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof(t));
}
static int move_bytes(int fd, int write_mode, int count) {
  static char data[16384];
  while (count > 0) {
    int size = count > 16384 ? 16384 : count;
    int rc = write_mode ? send(fd, data, size, MSG_NOSIGNAL)
                        : recv(fd, data, size, 0);
    if (rc < 0 && errno == EINTR)
      continue;
    if (rc <= 0)
      return -1;
    count -= rc;
  }
  return 0;
}
static int channel = -1, app = -1;
static int pairfork(int *fd) {
  int f[2];
  if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0, f))
    return -1;
  int pid = fork();
  if (pid < 0) {
    close(f[0]);
    close(f[1]);
    return -1;
  }
  close(f[pid ? 1 : 0]);
  *fd = f[pid ? 0 : 1];
  deadline(*fd);
  if (!pid)
    prctl(PR_SET_PDEATHSIG, SIGTERM);
  return pid;
}
int split_agents(void) { return pairfork(&channel); }
int reap_child(int pid) {
  int status;
  while (waitpid(pid, &status, 0) < 0)
    if (errno != EINTR)
      return -1;
  return status;
}
static int ip(char *const args[]) {
  int p = fork();
  if (p < 0)
    return -1;
  if (!p) {
    execv("/usr/bin/ip", args);
    _exit(127);
  }
  return reap_child(p);
}
int isolate(void) {
  if (unshare(CLONE_NEWNET)) {
    perror("unshare net");
    return -1;
  }
  return 0;
}
int link_peer(int peer) {
  char s[32];
  snprintf(s, sizeof s, "%d", peer);
  return ip((char *[]){"ip", "link", "add", "meshA", "type", "veth", "peer",
                       "name", "meshB", "netns", s, NULL});
}
int config_net(int server) {
  char *dev = server ? "meshB" : "meshA";
  char *addr = server ? "192.0.2.2/30" : "192.0.2.1/30";
  return ip((char *[]){"ip", "addr", "add", addr, "dev", dev, NULL}) ||
         ip((char *[]){"ip", "link", "set", dev, "up", NULL});
}
static void worker(int server) {
  close(channel);
  prctl(PR_SET_NAME, server ? "mesh-server" : "mesh-client", 0, 0, 0);
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0)
    _exit(2);
  deadline(fd);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(18080)};
  inet_pton(AF_INET, "192.0.2.2", &a.sin_addr);
  if (server) {
    if (bind(fd, (void *)&a, sizeof a) || listen(fd, 4) ||
        write(app, "L", 1) != 1)
      _exit(3);
    fd = accept(fd, NULL, NULL);
    if (fd < 0)
      _exit(4);
    deadline(fd);
  } else if (connect(fd, (void *)&a, sizeof a))
    _exit(5);
  char cmd;
  if (write(app, "R", 1) != 1)
    _exit(6);
  while (read(app, &cmd, 1) == 1 && cmd == 'T') {
    if (move_bytes(fd, !server, 1048576) || move_bytes(fd, server, 262144) ||
        write(app, "D", 1) != 1)
      _exit(7);
  }
  _exit(0);
}
int launch_app(int server) {
  int p = pairfork(&app);
  if (!p)
    worker(server);
  return p;
}
int signal_app(int c) {
  char ch = c;
  return send(app, &ch, 1, MSG_NOSIGNAL) == 1 ? 0 : -1;
}
int app_event(void) {
  char ch;
  return read(app, &ch, 1) == 1 ? ch : -1;
}
#include <time.h>
void syncpoint(void) {
  char c;
  if (write(channel, "x", 1) != 1) abort();
  if (read(channel, &c, 1) != 1) abort();
}
int launch_cmd(char *cmd, char *a, char *b, char *c) {
  int p = fork();
  if (p < 0) abort();
  if (!p) {
    prctl(PR_SET_PDEATHSIG, SIGTERM);
    execlp(cmd, cmd, a, b, *c ? c : NULL, NULL);
    perror(cmd);
    _exit(99);
  }
  return p;
}
int loopback_up(void) {
  return ip((char *[]){"ip", "link", "set", "lo", "up", NULL});
}
void wait_until(uint64_t ms) {
  struct timespec t = {ms / 1000, (ms % 1000) * 1000000};
  while (clock_nanosleep(CLOCK_REALTIME, TIMER_ABSTIME, &t, NULL) == EINTR) {}
}
int fixture_env(char *key, char *value, int overwrite) {
  return setenv(key, value, overwrite);
}
