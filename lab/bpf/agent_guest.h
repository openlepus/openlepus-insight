// PID 1 only. Local chunked HTTP fixture for the release Agent.
static pid_t launch_agent(const char *mode, int restricted) {
    pid_t p = fork();
    REQUIRE(p >= 0);
    if (!p) {
        if (restricted) REQUIRE(setuid(65534) == 0);
        setenv("OPENLEPUS_INSIGHT_TOKEN", "isolated-demo-only", 1);
        setenv("OPENLEPUS_INSIGHT_MODE", mode, 1);
#ifdef __aarch64__
        execl("/agent", "agent",
#else
        execl("/lib64/ld-linux-x86-64.so.2", "ld", "--library-path", "/lib64", "/agent",
#endif
              "guest", "http://127.0.0.2:19301", "*", NULL);
        _exit(99);
    }
    return p;
}

static char body[4194305], replay[4194305];

static size_t report(int listener, int retry) {
    int fd = accept(listener, NULL, NULL);
    REQUIRE(fd >= 0);
    FILE *in = fdopen(fd, "r");
    char line[1024];
    while (fgets(line, sizeof(line), in) && strcmp(line, "\r\n")) {}
    size_t used = 0;
    for (;;) {
        REQUIRE(fgets(line, sizeof(line), in) != NULL);
        size_t n = strtoul(line, NULL, 16);
        if (!n) break;
        REQUIRE(n < sizeof(body)-used);
        REQUIRE(fread(body+used, 1, n, in) == n);
        used += n;
        REQUIRE(fgets(line, sizeof(line), in) != NULL);
    }
    REQUIRE(fgets(line, sizeof(line), in) != NULL);
    body[used] = 0;
    dprintf(fd, "HTTP/1.1 %d Test\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", retry ? 503 : 200);
    fclose(in);
    return used;
}

static int fixture_listener(int family, int port) {
    int fd = socket(family, SOCK_STREAM|SOCK_CLOEXEC, 0), one=1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    if (family == AF_INET6) {
        struct sockaddr_in6 addr = {.sin6_family=AF_INET6,.sin6_port=htons(port),
                                    .sin6_addr=IN6ADDR_LOOPBACK_INIT};
        REQUIRE(!bind(fd,(void *)&addr,sizeof(addr)));
    } else {
        struct sockaddr_in addr = {.sin_family=AF_INET,.sin_port=htons(port),
                                   .sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
        REQUIRE(!bind(fd,(void *)&addr,sizeof(addr)));
    }
    REQUIRE(!listen(fd, 16));
    return fd;
}

static void pair_clients(int listener, int *client, int *server) {
    struct sockaddr_storage addr;
    socklen_t len=sizeof(addr);
    REQUIRE(!getsockname(listener,(void *)&addr,&len));
    *client=socket(addr.ss_family,SOCK_STREAM|SOCK_CLOEXEC,0);
    REQUIRE(!connect(*client,(void *)&addr,len));
    *server=accept4(listener,NULL,NULL,SOCK_CLOEXEC);
    REQUIRE(*server>=0);
}

static void short_flow(int listener, int reset) {
    int client,server;
    pair_clients(listener,&client,&server);
    send_data(client, 1024);
    receive_data(server, 1024);
    send_data(server, 512);
    receive_data(client, 512);
    if (reset) {
        struct linger opt={1,0};
        REQUIRE(!setsockopt(client,SOL_SOCKET,SO_LINGER,&opt,sizeof(opt)));
    }
    close(client);
    if (!reset) receive_data(server,0);
    close(server);
}

static uint64_t clock_us(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC,&t);
    return t.tv_sec*1000000ULL + t.tv_nsec/1000;
}

static int compare_time(const void *a, const void *b) {
    uint64_t x=*(const uint64_t *)a, y=*(const uint64_t *)b;
    return (x>y)-(x<y);
}

static void churn(int port) {
    uint64_t latency[1000];
    int listener=fixture_listener(AF_INET,port);
    uint64_t begin=clock_us();
    for (int i=0;i<1000;i++) {
        uint64_t start=clock_us();
        short_flow(listener,0);
        latency[i]=clock_us()-start;
    }
    uint64_t elapsed=clock_us()-begin;
    close(listener);
    qsort(latency,1000,sizeof(uint64_t),compare_time);
    printf("churn port=%d elapsed_us=%lu p50=%lu p95=%lu p99=%lu\n",
           port,elapsed,latency[499],latency[949],latency[989]);
}

#include "workload.h"

static void agent_lab(void) {
    int fd = socket(AF_INET, SOCK_STREAM|SOCK_CLOEXEC, 0);
    struct sockaddr_in addr = {.sin_family = AF_INET, .sin_port = htons(19301),
                               .sin_addr.s_addr = htonl(0x7f000002)};
    REQUIRE(bind(fd, (void *)&addr, sizeof(addr)) == 0 && listen(fd, 8) == 0);
    struct timeval timeout = {8,0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    int status;
    setenv("OPENLEPUS_INSIGHT_FORMAT","json",1);
    pid_t strict = launch_agent("hybrid", 1);
    REQUIRE(waitpid(strict, &status, 0) == strict && WIFEXITED(status) && WEXITSTATUS(status)==1);
    if (!access("/bench",F_OK)) churn(18200);
    for (int i=0; i<3; i++) {
        const char *mode = i == 0 ? "auto" : i == 1 ? "native" : "hybrid";
        pid_t agent = launch_agent(mode, i == 0);
        report(fd,1);
        strcpy(replay, body);
        report(fd,0);
        REQUIRE(!strcmp(body,replay));
        printf("mode=%s first=%s\n",mode,body);
        pid_t client;
        transfer(18100+i, &client, NULL);
        int ipv6=fixture_listener(AF_INET6,18110+i);
        short_flow(ipv6,0);
        close(ipv6);
        int reset=fixture_listener(AF_INET,18120+i);
        short_flow(reset,1);
        close(reset);
        size_t bytes = report(fd,0);
        printf("mode=%s second=%s\n",mode,body);
        kill(agent,SIGTERM);
        struct rusage usage;
        REQUIRE(wait4(agent, &status, 0, &usage) == agent);
        printf("workload mode=%s bytes=%zu rss_kib=%ld cpu_us=%ld\n",mode,bytes,usage.ru_maxrss,
               (usage.ru_stime.tv_sec+usage.ru_utime.tv_sec)*1000000L+usage.ru_stime.tv_usec+usage.ru_utime.tv_usec);
    }
    setenv("OPENLEPUS_INSIGHT_FORMAT","compact",1);
    for (int i=1; i<=2; i++) {
        const char *mode = i==1 ? "native" : "hybrid";
        pid_t agent=launch_agent(mode,0);
        size_t n=report(fd,1);
        REQUIRE(n>4 && !memcmp(body,"OLB1",4));
        memcpy(replay,body,n);
        REQUIRE(report(fd,0)==n && !memcmp(body,replay,n));
        if (!access("/bench",F_OK)) {
            // Settle both retry connections before the measured burst.
            receive_window(fd);
            churn(18200+i);
            size_t bytes=receive_window(fd);
            REQUIRE(number("\"closed\":") == (i==1 ? 0 : 2002));
            printf("churn-report mode=%s bytes=%zu %.370s\n",mode,bytes,body);
        }
        kill(agent,SIGTERM);
        REQUIRE(waitpid(agent,NULL,0)==agent);
    }
    if (!access("/bench",F_OK)) {
        struct rlimit nofile={25000,25000};
        REQUIRE(!setrlimit(RLIMIT_NOFILE,&nofile));
        if (!access("/profile",F_OK)) setenv("OPENLEPUS_INSIGHT_PROFILE","1",1);
        sample_load(fd,1000);
        sample_load(fd,10000);
    }
    close(fd);
}
