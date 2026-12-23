// Pointers never cross the map/ring boundary. Times use CLOCK_MONOTONIC.
struct sample {
    __u64 cookie, acked, received, birth, end, at, start_ns;
    __u32 pid, local[4], remote[4];
    __u16 port, peer, family;
    __u8 terminal, active, tx_fin, rx_fin, reset, started, sent_fin;
    char comm[16];
};
