# Architecture and accounting

One Server combines periodic socket snapshots from multiple Agents. The browser shows observed TCP relationships. The Agent can supplement snapshots with the [CO-RE probe](../agent/bpf/trace.bpf.c) tested in [isolated guests](../lab/bpf/README.md).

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

Only visible TCP LISTEN and ESTABLISHED sockets are sampled. The collector reads no payload. In native mode short-lived connections can disappear between samples. Counts exclude network overhead and correlation needs synchronized clocks and directly matching addresses.

| Endpoint | Contract |
| --- | --- |
| Ingest POST /report | Compact or JSON Batch with Bearer token. 200 success or identical replay, 400 malformed, 401 unauthorized, 409 conflicting or expired, 429 capacity limit |
| Management GET / | Minimal bootstrap with /bridge.js, /style.css and /web.wasm (application/wasm) |
| GET /snapshot | Latest complete Frame or null before the first result |
| GET /events | SSE ID is the window number. Each event carries a full Frame. Reconnect starts at the latest result. |

[Wire types](../wire/types.mbt) use decimal strings for unsigned 64-bit JSON values. Node names must be unique. Legacy reports remain valid. Version 2 adds optional lifecycle evidence, structured TCP listeners, boot and Agent identity, mode and quality counters. Send one logical batch per second in up to 32 parts of 2,048 rows. Each request has a 230 ms timeout with one retry after 30 ms on transport errors, 408, 429 or 5xx. Up to four workers share a 630 ms deadline. Never retry a rejected expired window.

Settle once 650 ms after the boundary. Missing nodes leave the current view. Physical availability is unknown. Late data, restarts and interruptions can cause gaps. Slow readers may skip frames. In-memory state includes pending reports, the latest Frame and a bounded Agent health cache. No historical query store is included.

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

## Hybrid collection

The Agent resolves the network namespace inode at startup, loads a precompiled skeleton and starts a dedicated ring reader before attachment. Partial startup failures release the reader, maps and links. Mode selection never changes host permissions. Native startup still needs readable procfs and both INET_DIAG families.

The kernel remembers connect and accept process context separately from descriptor ownership. It keys up to 32,768 entries by socket pointer inside the kernel and exports monotonic timestamps, endpoints, process identity, cookie and counters only. Active and passive opens, departures from ESTABLISHED and destruction drive accounting. Reset paths can clear counters before destruction. Save endpoints at establishment and preserve the larger pre-disconnect counters. SYN and acknowledged FIN corrections use role and state evidence. A creator label does not prove exclusive ownership after inheritance or transfer.

A 4 MiB kernel ring feeds a 65,536-sample bounded queue. The [ledger](../agent/ledger.mbt) matches start events by local endpoint pair within a scan and checks nonzero cookies, counters, inode and endpoint continuity across scans. Zero-cookie short connections use their birth time and endpoints. Terminal charges subtract the last observed cumulative counters. Pending marks expire after 60 seconds and replay keys after 30 seconds, each capped at 65,536. Loss, regression, late destruction and capacity truncation are visible. A gap cannot reconstruct connections that were never observed. The Agent rescans procfs every second, including after a loss.

## Ingestion

The [assembler](../server/ingest.mbt) verifies node, window, boot, report metadata, numbering, record count and duplicate content before settling. Listeners appear once in part zero. Each request is limited to 4 MiB and 20,000 rows. Decoded row counts are capped at 65,536 per version 2 report. The wire budgets are 32 MiB per node and 64 MiB per window across up to 128 nodes. Actual decoded heap usage can be larger. Incomplete reports contribute no current rates. Reused tuples without a unique peer remain in the ambiguous observations list, excluded from unique totals.

The live Frame distinguishes active sockets, closures, unknown attribution, late terminal records, failed map updates, dropped samples and gaps. Agent status keeps up to 512 recently seen nodes for five minutes. A missing window means delayed, three missing windows mean offline. Recovery is reported on the next healthy observation. Neither status proves physical availability.

## Compact uploads

The [MoonBit codec](../wire/compact.mbt) encodes each fragment independently. The Agent uses `OPENLEPUS_INSIGHT_FORMAT=compact` by default. Choose `json` explicitly for a previous Server. A retry reuses the original bytes. The Server selects compact decoding for `Content-Type: application/vnd.openlepus.insight.v1` and preserves the existing JSON path otherwise. Both paths use the same authentication, assembly and settlement rules. The byte budget counts the received representation.

The payload starts with ASCII `OLB1`, a single UTF-8 JSON Batch with empty rows, LF and a row count. Integers use canonical unsigned LEB128. Strings have a byte length and strict UTF-8 content. Each row contains two endpoints, owner, cookie, TX, RX and a flag byte. Bit 0 adds lifecycle instance, end time, role and actor. Bits 1 and 2 mean closed and reset.

A host reference of zero defines the next string, indexed from one. Port code zero keeps a literal endpoint. Positive codes append a colon and the decimal value of the code minus one. Owner zero means unknown, one defines a PID, start ticks and name, and references begin at two. Actor and holder share the dictionary. The node and listener inventory stay in the envelope. Decoding rejects unknown references, overflow, invalid flags, truncation, trailing data and more than 2,048 rows. No dictionary survives the request.
