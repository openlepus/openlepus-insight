// Optional, guest-only comparison with the same loopback clients held open.
static uint64_t cpu_us(pid_t pid) {
    clockid_t clock;
    struct timespec t;
    REQUIRE(!clock_getcpuclockid(pid,&clock) && !clock_gettime(clock,&t));
    return t.tv_sec*1000000ULL + t.tv_nsec/1000;
}

static void probe_cost(void) {
    uint32_t id=0;
    uint64_t calls=0, ns=0;
    while (!bpf_prog_get_next_id(id,&id)) {
        int fd=bpf_prog_get_fd_by_id(id);
        if (fd<0) continue;
        struct bpf_prog_info info={};
        uint32_t size=sizeof(info);
        if (!bpf_obj_get_info_by_fd(fd,&info,&size) &&
            (info.type==BPF_PROG_TYPE_KPROBE || info.type==BPF_PROG_TYPE_RAW_TRACEPOINT)) {
            calls+=info.run_cnt;
            ns+=info.run_time_ns;
        }
        close(fd);
    }
    printf("guest trace programs calls=%lu ns=%lu\n",calls,ns);
    id=0;
    while (!bpf_map_get_next_id(id,&id)) {
        int fd=bpf_map_get_fd_by_id(id);
        if (fd<0) continue;
        struct bpf_map_info info={};
        uint32_t size=sizeof(info);
        if (!bpf_obj_get_info_by_fd(fd,&info,&size) &&
            (!strcmp(info.name,"events") || !strcmp(info.name,"owners"))) {
            char path[64],line[128];
            snprintf(path,sizeof(path),"/proc/self/fdinfo/%d",fd);
            FILE *in=fopen(path,"r");
            if (in) {
                while (fgets(line,sizeof(line),in))
                    if (!strncmp(line,"memlock:",8)) printf("map %s %s",info.name,line);
                fclose(in);
            }
        }
        close(fd);
    }
}

static unsigned number(const char *key) {
    char *p=strstr(body,key);
    REQUIRE(p!=NULL);
    return strtoul(p+strlen(key),NULL,10);
}

static size_t receive_window(int sink) {
    size_t bytes=report(sink,0);
    REQUIRE(!memcmp(body,"OLB1",4));
    unsigned count=number("\"parts\":");
    unsigned window=number("\"window\":\"");
    unsigned mask=1U << number("\"part\":");
    for (unsigned j=1;j<count;j++) {
        bytes+=report(sink,0);
        REQUIRE(window==number("\"window\":\""));
        mask|=1U<<number("\"part\":");
    }
    REQUIRE(count<32 && mask==(1U<<count)-1);
    return bytes;
}

static void sample_load(int sink, int sockets) {
    int listener=fixture_listener(AF_INET,18400+sockets/1000);
    int *fds=calloc(sockets,sizeof(int));
    REQUIRE(fds!=NULL);
    for (int i=0;i<sockets;i+=2) pair_clients(listener,&fds[i],&fds[i+1]);
    for (int i=0;i<3;i++) {
        const char *mode=i==0?"disabled":i==1?"native":"hybrid";
        pid_t agent=i ? launch_agent(mode,0) : -1;
        int stats=i==2 ? bpf_enable_stats(BPF_STATS_RUN_TIME) : -1;
        if (i) receive_window(sink);
        uint64_t start=clock_us(), cpu=i ? cpu_us(agent) : 0;
        for (int round=0;round<4;round++) {
            uint64_t begin=clock_us();
            for (int j=0;j<sockets;j+=2) {
                send_data(fds[j],1024);
                receive_data(fds[j+1],1024);
            }
            uint64_t duration=clock_us()-begin;
            if (!i) {
                printf("baseline sockets=%d write_us=%lu\n",sockets,duration);
                usleep(1000000);
                continue;
            }
            size_t bytes=receive_window(sink);
            int parts=number("\"parts\":");
            printf("steady mode=%s sockets=%d round=%d write_us=%lu bytes=%zu scan_ms=%u parts=%d records=%u unknown=%u\n",
                mode,sockets,round,duration,bytes,number("\"scan_ms\":"),parts,number("\"records\":"),number("\"unknown\":"));
        }
        if (i) {
            uint64_t cost=cpu_us(agent)-cpu, elapsed=clock_us()-start;
            if (stats>=0) { probe_cost(); close(stats); }
            kill(agent,SIGTERM);
            struct rusage usage;
            REQUIRE(wait4(agent,NULL,0,&usage)==agent);
            printf("cost mode=%s sockets=%d cpu_us=%lu elapsed_us=%lu rss_kib=%ld\n",
                   mode,sockets,cost,elapsed,usage.ru_maxrss);
        }
    }
    for (int i=0;i<sockets;i++) close(fds[i]);
    free(fds);
    close(listener);
}
