# Architecture and accounting

One Server combines periodic socket snapshots from multiple Agents. The browser shows observed TCP relationships. The Agent can supplement snapshots with the [CO-RE probe](../agent/bpf/trace.bpf.c) tested in [isolated guests](../lab/bpf/README.md).

## Existing implementation

```mermaid
flowchart LR
  A[Agent A] -->|POST /report| S[Server]
  B[Agent B] -->|POST /report| S
  S --> W[Window and deduplication]
  W --> T[Topology and processes]
  T -->|GET /events/summary| U[Web UI]
  T -->|GET /snapshot| Q[Latest snapshot]
```

[Linux adapters](../agent/linux.c) query INET_DIAG, parse TCP_INFO and expose directory and record operations over FFI. [MoonBit procfs code](../agent/procfs.mbt) resolves socket links and checks process identity before and after the descriptor scan. The [collector](../agent/collector.mbt) joins file descriptors by inode, recording PID, start and name. Adjacent successful samples must agree on cookie and inode before subtracting monotonic counters. Sample at whole seconds and number the window by its ending Unix second. Use acknowledged TX and received RX. Multiple or changing holders and restricted permissions can leave ownership unknown.

Only visible TCP LISTEN and ESTABLISHED sockets are sampled. The collector reads no payload. In native mode short-lived connections can disappear between samples. Counts exclude network overhead and correlation needs synchronized clocks and directly matching addresses.

| Endpoint | Contract |
| --- | --- |
| Ingest POST /report | Compact or JSON Batch with Bearer token. 200 success or identical replay, 400 malformed, 401 unauthorized, 409 conflicting or expired, 429 capacity limit |
| Management GET / | Minimal bootstrap with /bridge.js, /style.css and /web.wasm (application/wasm) |
| GET /snapshot | Latest complete Frame or null before the first result |
| GET /events/summary | Latest settled window, Agent diagnostics, hosts and directional process and service relationships. No individual socket rows. |
| GET /events | SSE ID is the window number. Each event carries a full Frame. Reconnect starts at the latest result. |

[Wire types](../wire/types.mbt) use decimal strings for unsigned 64-bit JSON values. Node names must be unique. Legacy reports remain valid. Version 2 adds optional lifecycle evidence, structured TCP listeners, boot and Agent identity, mode and quality counters. Send one logical batch per second in up to 32 parts of 2,048 rows. Each request has a 230 ms timeout with one retry after 30 ms on transport errors, 408, 429 or 5xx. Up to four workers share a 630 ms deadline. Never retry a rejected expired window.

Settle once 650 ms after the boundary. Missing nodes leave the current view. Physical availability is unknown. Late data, restarts and interruptions can cause gaps. Slow readers may skip frames. In-memory state includes pending reports, the latest Frame and a bounded Agent health cache. The Server stores committed history separately in DuckDB.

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

The [Wasm-GC workspace](../web/main.mbt) keeps live input separate from pinned reads. It retains up to 1,800 recent seconds and 1,440 minute buckets. Selecting a relationship scopes a separate series and the connection query. An interval sums observed bytes. Active counts refer to its final second or the maximum in minute mode. Empty buckets break lines. Minute points keep peak timestamps. The browser never reconstructs sockets or process pairs from minute data.

[MoonBit views](../web/list.mbt) escape labels and register opaque selections by index. The [bridge](../web/bridge.js) handles Wasm loading, DOM, input, SSE and cancellation per query slot. The map limits the initial drawing to 128 hosts, 512 lines and five processes per host. Rankings are independent. Relationship and inventory reads stop at 40 pages of 500 and flag incomplete results.

## Hybrid collection

The Agent resolves the network namespace inode at startup, loads a precompiled skeleton and starts a dedicated ring reader before attachment. Partial startup failures release the reader, maps and links. Mode selection never changes host permissions. Native startup still needs readable procfs and both INET_DIAG families.

The kernel remembers connect and accept process context separately from descriptor ownership. It keys up to 32,768 entries by socket pointer inside the kernel and exports monotonic timestamps, endpoints, process identity, cookie and counters only. Active and passive opens, departures from ESTABLISHED and destruction drive accounting. Reset paths can clear counters before destruction. Save endpoints at establishment and preserve the larger pre-disconnect counters. SYN and acknowledged FIN corrections use role and state evidence. A creator label does not prove exclusive ownership after inheritance or transfer.

A 4 MiB kernel ring feeds a 65,536-sample bounded queue. The [ledger](../agent/ledger.mbt) retains up to 65,536 unmatched starts through the following scan, matches local endpoint pairs and checks nonzero cookies, counters, inode and endpoint continuity across scans. Zero-cookie short connections use their birth time and endpoints. Exit during the last scan remains eligible for reconciliation. The lifecycle actor is separate from the observed holder. Terminal charges subtract the last observed cumulative counters. Pending marks expire after 60 seconds and replay keys after 30 seconds, each capped at 65,536. Loss, regression, late destruction and capacity truncation are visible. A gap cannot reconstruct connections that were never observed. The Agent rescans procfs every second, including after a loss.

## Ingestion

The [assembler](../server/ingest.mbt) verifies node, window, boot, report metadata, numbering, record count and duplicate content before settling. Listeners appear once in part zero with a 1 MiB Agent budget for both encoded lists. Trimmed entries increment the omission count. After a scheduling delay the Server settles buffered windows in order and counts skipped windows without iterating across the entire time jump. Each request is limited to 4 MiB and 20,000 rows. Decoded row counts are capped at 65,536 per version 2 report. The wire budgets are 32 MiB per node and 64 MiB per window across up to 128 nodes. Actual decoded heap usage can be larger. Incomplete reports contribute no current rates. Reused tuples without a unique peer remain in the ambiguous observations list, excluded from unique totals.

The live Frame distinguishes active sockets, closures, unknown attribution, late terminal records, failed map updates, dropped samples and gaps. Agent status keeps up to 512 recently seen nodes for five minutes. A missing window means delayed, three missing windows mean offline. Recovery is reported on the next healthy observation. Neither status proves physical availability.

## Compact uploads

The [MoonBit codec](../wire/compact.mbt) encodes each fragment independently. The Agent uses `OPENLEPUS_INSIGHT_FORMAT=compact` by default. Choose `json` explicitly for a previous Server. A retry reuses the original bytes. The Server selects compact decoding for `Content-Type: application/vnd.openlepus.insight.v1` and preserves the existing JSON path otherwise. Both paths use the same authentication, assembly and settlement rules. The byte budget counts the received representation.

The payload starts with ASCII `OLB1`, a single UTF-8 JSON Batch with empty rows, LF and a row count. Integers use canonical unsigned LEB128. Strings have a byte length and strict UTF-8 content. Each row contains two endpoints, owner, cookie, TX, RX and a flag byte. Bit 0 adds lifecycle instance, end time, role and actor. Bits 1 and 2 mean closed and reset.

A host reference of zero defines the next string, indexed from one. Port code zero keeps a literal endpoint. Positive codes append a colon and the decimal value of the code minus one. Owner zero means unknown, one defines a PID, start ticks and name, and references begin at two. Actor and holder share the dictionary. The node and listener inventory stay in the envelope. Decoding rejects unknown references, overflow, invalid flags, truncation, trailing data and more than 2,048 rows. No dictionary survives the request.

## Local history

Keep `dist/lib/libduckdb.so` with the Server. Use a private writable working directory or set `OPENLEPUS_INSIGHT_DB` to an absolute database path in an existing private directory. The default is `insight.duckdb`. One process owns the file. Preserve its WAL on restart. The management listener has no login yet. Bind it to loopback and use a trusted tunnel.

The [MoonBit encoder](../server/facts.mbt) consumes all matched flows before preview trimming. Store host, process and service evidence with each relationship. Relationship IDs and detail ordinals are local to that second. Join using both ts and rid. Process keys include node, boot, PID, start ticks and name. Legacy data without reliable boot or process start evidence has window-local identity. Empty owners and service port zero indicate missing evidence. Endpoint ordering is independent of service role. A service side of 1 denotes A and 2 denotes B. Open counts track newly seen lifecycle instances between consecutive windows and can miss opens on initial observation or in Native mode.

The [schema](../server/schema.mbt) keeps per-second counters and flags in `flow_tick`. Address, port, cookie and instance pairs live in `socket_origin`, keyed by origin second and slot. Only an exact match against the previous active endpoints can reuse a committed origin. Slots refresh after 41–60 seconds to spread out writes. Closure ends reuse. Expiration keeps an extra 59 seconds of origins for the oldest visible ticks. The writer resets reuse on reconnect and discards pending work if the durable cutoff moved backward.

The `retained_flow` view combines original M3 `flow_1s` rows with the new details. Opening an M3 file adds tables and a view without rewriting existing rows. Before upgrading, stop the Server and back up the database together with any WAL. Older binaries cannot read new detail rows or expire the new tables. To revert, restore the matching backup under the older binary and keep the newer file separate. Windows since the backup will be absent from that restored copy.

[Storage](../server/writer.mbt) queues at most ten windows and 16 MiB of encoded work. A single writer commits facts and cutoff together. Read lanes use independent connections to the same instance. The [native adapter](../server/duck.c) runs blocking DuckDB calls on worker threads and copies the result after completion. Only the event loop uses MoonBit runtime objects. Storage failures keep live service running and retry after two seconds. Missing timestamps are gaps. The transient dropped counter resets at restart.

[Maintenance](../server/retention.mbt) labels seconds and minutes by their ending Unix second. Minute 120 contains seconds 61 through 120. Minute peaks use the maximum combined sample. Coverage counts only seconds with a row for the entity. Quality bits are 1 single, 2 skew, 4 unknown owner, 8 incomplete or conflicting and 16 detail shortened under pressure. Check overview and coverage alongside individual queries. Under pressure the detail horizon can shrink to 60 seconds. The database plus WAL threshold is 1,792 MiB and the temporary file setting is 256 MiB. Disk usage can exceed these targets. Deletion and checkpointing do not guarantee immediate file shrinkage.

### Verification API

Use GET on the management listener under `/api/history/`. Byte counters are decimal strings.

| Route | Result |
| --- | --- |
| status, bounds | Live and committed seconds, completed minute cutoff (`rolled`), availability, pressure, sampled resource use and earliest retained windows |
| inventory, health | Aggregated entity counters and last Agent state within a selection, respectively |
| series, pair_series | Directional chart buckets. Process pairs are available at second resolution only. |
| overview, coverage | Global seconds and per-node health |
| hosts, processes, topology, services | Aggregated directional traffic by entity or link |
| relationships | Process pairs and service endpoints, with host and service_port filters for client attribution |
| conflicts | Five minutes of ambiguous observations, excluded from deduplicated totals |
| flows | Connection rows with both endpoints, cookies, instances, owners, service and flags |
| rankings | Aggregates by scope with sort set to total, tx, rx or active |
| trends | Series for scope global, host, link, process or service. Use step=60s for minutes |

Use range=1m, 5m, 15m or 30m for seconds and range=24h for minute trends. Flows accept up to 5m. Use window for one slot or end for an inclusive fixed cutoff. Use start and end together for inclusive selections. Default page size is 100 and maximum is 500, or 1,800 for overview and series. Filter flows by host and other, process_id and other_process, service_ip and service_port, search, min_bytes or quality. Set direction to asc or desc before paging. The exact relation filters proc_a, proc_b, svc and svc_ip use a dot prefix to distinguish empty values from omitted fields. Use svc_port for the matching numeric port. Repeat end or window with offset to page through a stable sort. Restart the query when the requested page expires. URL-encode host, peer and process_id values. Reuse the process entity returned by processes as the opaque process_id. Minute reads are bounded by the completed rollup. Active rankings use the count at the selected end. If pressure has evicted flow or conflict data, the entire query returns 410 with `error` set to `expired` or `partial`. Repeat with a narrower interval for retained rows. The API rejects invalid ranges with 400, overload with 429, unavailable reads with 503 and deadlines with 504.

```sh
curl 'http://127.0.0.1:19302/api/history/status'
curl 'http://127.0.0.1:19302/api/history/relationships?host=db-01&service_port=5432&range=15m'
curl 'http://127.0.0.1:19302/api/history/trends?scope=global&range=24h&limit=500'
```
