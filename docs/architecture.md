# Architecture and accounting

One Server combines reports from multiple Agents. The browser shows observed TCP relationships. [Requirements](requirements.md) define the next release. The [existing implementation](#existing-implementation) uses periodic snapshots. [Milestone 1](handoff.md) exercises the hybrid design in isolated guests.

## Target architecture

```mermaid
flowchart LR
  N[INET_DIAG and TCP_INFO] --> R[Agent socket registry]
  P[Processes and listeners] --> R
  B[eBPF lifecycle events] --> Q[Continuous ring consumption]
  Q --> R
  R --> W[One-second accounting]
  W -->|HTTP batches| M[Server correlation and deduplication]
  M --> D[Five-minute connection detail]
  M --> A[Process and service aggregation]
  A --> H[Thirty-minute history]
  A --> S[Shared live summaries]
  D --> T[On-demand queries]
  H --> T
  S -->|SSE| U[Authenticated browser]
  T -->|HTTP| U
```

### Platforms and capability detection

Support Linux 5.15+ on x86_64 and ARM64. Only the Agent needs to probe eBPF. Check actual target BTF, permissions, Map creation, verifier results and attachment. Vendor kernels and policy vary within a version.

| Proposed mode | Startup policy |
| --- | --- |
| `auto` (default) | Enable hybrid collection when core probes succeed. Clean up partial attachments before falling back to Native. Report optional features separately. |
| `native` | Use snapshots and process resolution only. Flag possible gaps for short connections. |
| `hybrid` | Require core eBPF and native capabilities. Release resources and exit with the failing stage and reason on startup failure. |

Report mode, available events, fallback reason, last reconciliation, unknown owners, dropped events and failed map updates. Mark affected windows and reconcile current state after loss. Reconciliation cannot recover short connections already gone.

### Collection and identity

1. Start event consumption before aligning the initial native snapshot. Baseline existing sockets at their first valid counters. Continue INET_DIAG and TCP_INFO snapshots on second boundaries for current sockets, counters and listeners.
2. Embed precompiled eBPF C using libbpf and CO-RE. Observe transitions via `inet_sock_set_state` and final counters via `tcp_destroy_sock`. Capture active process context at `tcp_v4_connect` and eventually `tcp_v6_connect`, and accept context on return from `inet_csk_accept`. Check layouts and attachability on each target.
3. For production, limit events to TCP in the target network namespace. Keep bounded socket state and failure counters in maps, draining the ring continuously. Avoid per-packet TC/XDP and per-call tracing. Retransmission tracing is a P1 candidate.
4. Keep lifecycle decisions in MoonBit Native. C adapts loading, event access and system interfaces. Process identity includes host, boot instance, PID and start time. A callback's current task may be unrelated to the holder. Creation, acceptance and current ownership are distinct observations.
5. Seed ownership from /proc. Validate cached socket and process identity. Recheck inheritance, descriptor transfer, shared ownership, event loss and changes. Trial a 30–60 second full reconciliation interval. Preserve bytes with unknown ownership when ambiguous.

### Window accounting

- Correlate event and snapshot observations by local socket instance. A cookie can be zero until generated. Use lifetime, inode and endpoint evidence, and capture ports before teardown. Pointers and tuples can be reused. Never match hosts by cookie.
- Align monotonic events with wall-clock windows. State end and destruction may occur at different times. Track the last charged cumulative value per direction using confirmed TX and received RX. A TX sequence of 100, 120 and 128 MiB at destruction charges 20 then 8 MiB. A repeated terminal event adds zero. A stale snapshot cannot revive a closed instance.
- For connections wholly inside a window, establish a verified start and final value. Check handshake and FIN sequence space, resets, delayed ACKs and late destruction separately. Rebaseline with a visible gap on uncertain identity or regression. The orderly-close fixture's offsets are specific to its sequence.
- Match reversed endpoints using window and lifecycle evidence, including mixed Native and Hybrid hosts. Retain distinct local instances on rapid tuple reuse. Flag ambiguous matches. Track closures separately from active counts. Retain the existing cutoff by default and expose late data without rewriting settled windows.

### Transport and reads

Keep per-second HTTP batches and old JSON compatibility. Extend reports with version, capabilities, instance and terminal records, service evidence and completeness. Structure listeners by host, protocol, address and port. Leave uncertain roles unknown.

High churn can exceed current limits. Group fragments by node, boot instance and window. Verify numbering, totals and replay content, settle once and mark incomplete batches at cutoff. Measure before adding compact encoding or incremental reports. Deltas require full recovery after loss or restart.

Push shared view summaries over SSE. Fetch details and historical windows on demand over HTTP. Check object, window and active selection on response. Cancel stale subscriptions and restore current selection after reconnect. Authenticate management snapshots, streams and history separately from Agent uploads.

### Bounded in-memory history

Use two rings of immutable second windows with a shared timestamp per slot. History can reset on restart. No external database is required.

| Region | Contents |
| --- | --- |
| Live state | Active identities, health and latest summaries, isolated from historical reads |
| 300 windows | Connection ID, status and directional bytes per flow including same-second closures |
| 1,800 windows | Global, host, host-link and process metrics plus relationships keyed by both process instances and service endpoint. Keep counts, directional bytes and quality. Ephemeral client ports stay in detail. |
| Dictionaries | Share definitions of hosts, processes, services, relationships and connections. Version identity changes. Reclaim entries after the last referencing window and in-flight read. Relationships must survive detail expiry independently. |

Locate a slot by second modulo capacity and validate its timestamp. Distinguish empty windows from zero rates. Compare sorted compact records with block indexes for range queries. Bound the lifetime of reader references. Never mix two generations of a reused slot.

Aggregate captured traffic before applying detail budgets. Under short-flow pressure reclaim oldest details first and expose reason, affected interval, missing counts and available coverage. Resume complete new windows on recovery and preserve gap markers. Keep the 30-minute aggregate requirement and one-second peaks. Size limits require [load validation](development.md).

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

[Linux adapters](../agent/linux.c) query INET_DIAG, parse TCP_INFO and scan /proc. The [collector](../agent/collector.mbt) joins file descriptors by inode, recording PID, start and name. Adjacent successful samples must agree on cookie and inode before subtracting monotonic counters. Sample at whole seconds and number the window by its ending Unix second. Use acknowledged TX and received RX. Multiple or changing holders and restricted permissions can leave ownership unknown.

Only visible TCP LISTEN and ESTABLISHED sockets are sampled. The collector reads no payload. Short-lived connections can disappear between samples. Counts exclude network overhead and correlation needs synchronized clocks and directly matching addresses.

| Endpoint | Contract |
| --- | --- |
| Ingest POST /report | JSON Batch with Bearer token. 200 success or identical replay, 400 malformed, 401 unauthorized, 409 conflicting or expired, 429 node limit |
| Management GET / | Web UI with /web.js |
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
