struct sample {
    __u64 cookie;
    __u64 acked;
    __u64 received;
    __u32 pid;
    __u16 port;
    __u16 peer;
};
