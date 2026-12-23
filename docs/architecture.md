# Architecture and accounting

One Server combines periodic socket snapshots from multiple Agents. The browser shows observed TCP relationships. The [eBPF experiment](../lab/bpf/README.md) runs separately in isolated guests.

## Existing implementation

```mermaid
flowchart LR
  A[Agent A] -->|POST /report| S[Server]
  B[Agent B] -->|POST /report| S
  S --> W[Window and deduplication]
  W --> T[Topology and processes]
  T -->|GET /events| U[Web UI]
  T -->|GET /snapshot| Q[Latest snapshot]
```

[Linux adapters](../agent/linux.c) query INET_DIAG, parse TCP_INFO and expose directory and record operations over FFI. [MoonBit procfs code](../agent/procfs.mbt) resolves socket links and checks process identity before and after the descriptor scan. The [collector](../agent/collector.mbt) joins file descriptors by inode, recording PID, start and name. Adjacent successful samples must agree on cookie and inode before subtracting monotonic counters. Sample at whole seconds and number the window by its ending Unix second. Use acknowledged TX and received RX. Multiple or changing holders and restricted permissions can leave ownership unknown.

Only visible TCP LISTEN and ESTABLISHED sockets are sampled. The collector reads no payload. Short-lived connections can disappear between samples. Counts exclude network overhead and correlation needs synchronized clocks and directly matching addresses.

| Endpoint | Contract |
| --- | --- |
| Ingest POST /report | JSON Batch with Bearer token. 200 success or identical replay, 400 malformed, 401 unauthorized, 409 conflicting or expired, 429 node limit |
| Management GET / | Minimal bootstrap with /bridge.js, /style.css and /web.wasm (application/wasm) |
| GET /snapshot | Latest complete Frame or null before the first result |
| GET /events | SSE ID is the window number. Each event carries a full Frame. Reconnect starts at the latest result. |

[Wire types](../wire/types.mbt) use decimal strings for unsigned 64-bit JSON values. Node names must be unique. One batch per node per second, with a 230 ms timeout and one retry after 30 ms on network error. Limits are 4 MiB and 20,000 rows per batch, 128 nodes per window. Capacity requires separate measurement.

Settle once 650 ms after the boundary. Missing nodes leave the current view. Physical availability is unknown. Late data, restarts and interruptions can cause gaps. Slow readers may skip frames. Only pending reports and the latest Frame remain in memory.

Group endpoint pairs in each window and scope loopback by node. Count each TX once on pairs, comparing against opposite RX. Use TX + RX for singles. Exclude conflicts with multiple candidates. ACK timing and observation changes can skew counts.

| Field | Meaning |
| --- | --- |
| raw / unique | Sum of endpoint TX and RX / deduplicated bytes |
| pairs / singles | Paired and single-sided flows |
| skew / conflicts | Discrepant counts and ambiguous groups |
| hosts | Network processes and listeners by reporting host |
| links | All flows and directional totals per host pair, external peers by IP |
| edges | Top 100 flows by deduplicated traffic |

[Topology](../server/topology.mbt) aggregates before ranking and reverses counters with endpoint order. Neither side implies initiator. The [layout](../web/layout.mbt) uses connected components and breadth-first levels. [Selection](../web/topology.mbt) follows node and link identity. Rates leave levels intact. Width is capped, numeric labels are authoritative and selectors help with dense graphs.

[MoonBit components](../web/ui.mbt) construct DOM and SVG trees with separate text and attribute nodes. The [Wasm-GC entry point](../web/main.mbt) dispatches stream and selection messages and retains up to 60 samples per page. Replaying the latest window replaces its point. The [browser bridge](../web/bridge.js) handles Wasm loading, EventSource, DOM operations, focus and scrolling. A reload discards that local history.
