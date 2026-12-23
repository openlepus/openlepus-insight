// Linux process counters for the isolated storage benchmark.
#include <time.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/resource.h>

int64_t lab_clock(int cpu) {
    struct timespec t;
    clock_gettime(cpu ? CLOCK_PROCESS_CPUTIME_ID : CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}

int64_t lab_peak(void) {
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    return usage.ru_maxrss;
}

int64_t lab_writes(void) {
    FILE *f = fopen("/proc/self/io","r");
    if (!f) return -1;
    char line[128];
    long long n = -1;
    while (fgets(line,sizeof(line),f))
        if (sscanf(line,"write_bytes: %lld",&n) == 1) break;
    fclose(f);
    return n;
}
