# Product scope and acceptance

Insight is an independent TCP monitor for Linux servers in small businesses and homelabs. A single Server combines Agent observations without special switches or routers. Operators should be able to follow a traffic peak from the host map to a process, service and individual connection. The next release is provisionally called v0.2. P0 is core scope. P1 enhancements may ship separately. See the [current baseline](#current-baseline) for shipped behavior.

## Decisions

| ID | Scope |
| --- | --- |
| D01 | Linux 5.15+ on physical hosts and VMs. Both x86_64 and ARM64 are release targets. Observe TCP in the Agent's network namespace. |
| D02 | Show observed private and public peers without Agents. Allow hiding them. Mark remote ownership unknown. Two unmonitored endpoints are invisible. |
| D03 | Retain global, host, process, host-link, process-link and service-port aggregates every second for 30 minutes. Keep individual connections at one-second resolution for five minutes. Share one timeline across views. |
| D04 | Server restarts may discard history. Show the available interval and gaps. |
| D05 | Require basic login for all management data including snapshots, streaming and history. Authenticate Agent uploads separately. Defer account and role administration. |
| D06 | Filter live and past traffic by observed service. After individual flows expire, preserve the client hosts, process instances, directional bytes and counts for each confirmed server port. |
| D07 | Introduce hybrid eBPF collection with automatic detection and native snapshot fallback. Expose actual capabilities, degradation reasons and loss per Agent. |
| D08 | Keep all successfully captured short connections for five minutes by default. Only degrade detail retention when an explicit resource budget is exceeded. Show cause, affected time and coverage. Include captured bytes and counts in 30-minute aggregates. |

## User scenarios

- A small business operator selects a database traffic peak ten minutes ago, then traces both directions and connection counts to the responsible application process. The process may have exited. Details have expired but the aggregate relationship remains.
- A developer follows a Java connection pool to PostgreSQL. Three minutes later, the historical list distinguishes client ports and both PIDs even for closed connections.
- A homelab owner installs one Agent on a Linux NAS. Show PC uploads and outbound backups separately, identify the NAS process and allow public peers to be hidden. Draw only observed relationships.

## P0 workflows

Use the overview to enter topology, hosts, processes, connections and Agent management. Preserve time when moving from rankings into details.

| ID | Area | Acceptance |
| --- | --- | --- |
| F01 | Overview | Show enrolled and reporting hosts, active connections and links, network processes, deduplicated traffic, trends, rankings, collection health and update time for the same window. |
| F02 | Host topology | Default to hosts with names, addresses, state, rates and counts. Combine each pair into one link with direction, both rates, total, count and observation status. Keep isolated reporting hosts selectable. |
| F03 | Process topology | Switch to all processes grouped by host, expand one host or focus on direct peers of a process. Distinguish namesakes, reused PIDs and identical PIDs on different hosts. |
| F04 | Interaction | Support zoom, pan, drag, layout, search, highlight and drill-down. Preserve positions, viewport, filters and selection on refresh. Restore the selected view on reconnect. |
| F05 | Host details | Show identity, Agent status, last report, traffic history, peers and their rates, network processes with PID, rates and counts, and listeners with address, port, protocol and ownership. |
| F06 | Process details | Show host, instance, name, PID, listeners, both trends, connection and peer counts. Sort, filter and navigate by peer host, process or port. Trace clients from a service. |
| F07 | Connections | Both link levels expose totals, trends, counts and observation quality. List both addresses, ports, owners, PIDs, TCP state and rates. Sort, filter and page through all flows beyond the first 100. |
| F08 | Rankings | Rank hosts, processes, both link types and flows by TX, RX, total and applicable counts. Navigate to matches. Filter by name, IP, PID, port, rates and observation or Agent state. Clearing filters restores all results. Keep topology independent of ranking limits. |
| F09 | Agents | Show identity, address, version, last success, scan duration and volume. Distinguish delayed, offline, impaired and recovered reporting. Never carry forward stale rates. Isolate failures by node. |
| F10 | Access | Block unauthenticated reads and subscriptions. Keep credentials in controlled configuration, support transport protection and exclude packet bodies. |
| F11 | TCP lifecycle | Capture connect, accept, close and connections entirely between samples in enhanced mode. Charge overlapping observations once. Separate end-of-window activity from closures during the window. |
| F12 | Quality | Distinguish unavailable features, missed events, budget degradation and normal expiry. Show incomplete coverage live and in history. Resume complete retention for new windows automatically when capacity recovers. |

### P0 history and accounting

- Offer 1, 5, 15 and 30 minute ranges. Keep the same second across topology, rankings and details. Continue sampling while viewing history. Return to live in one action. Zooming must preserve a one-second peak.
- Expire 1,800 aggregate and 300 detail slots by time. Distinguish zero, unobserved, missed and expired data. Never substitute current values for a past gap.
- At ten minutes, filter db-01:5432 and exclude traffic to 5433 on the same machine. Leave service role unknown without evidence. Port magnitude alone is insufficient.
- Replay several connections opened and closed between snapshots. At three minutes check each captured flow, at ten minutes check counts and bytes. Under D08 show missing detail explicitly.
- For 1 MiB from A and 256 KiB from B, each endpoint sees 1.25 MiB. Raw total is 2.5 MiB and unique total 1.25 MiB. Replay adds zero. Swapping endpoints swaps the associated directions. Compare TX against opposite RX. Keep discrepancies, exclude ambiguous matches and isolate loopback by host.
- Count confirmed host traffic even where ownership is unknown. These are TCP data counts. Sampling gaps, permissions, ACK timing and clock skew affect accuracy. See [validation cases](development.md).

### P1 diagnostics

Show first observation, observed duration and cumulative directional bytes. First observation can follow establishment. Report RTT, variation, retransmissions and send/receive queues by observing endpoint, with units, period and availability.

## Delivery and boundaries

Share summaries across viewers and fetch details on demand. Stop old subscriptions on selection changes. Bound slow readers and memory. Support Agent reconnect, idempotent retries, clock and sampling diagnostics, local demos, multi-host setup, managed services and installation, upgrade, stop and removal instructions.

Defer discovery of unmonitored devices, router and gateway integration, mirroring, NAT correlation, container-specific support, UDP/QUIC/ICMP, system monitoring, content inspection, long-term storage, anomaly detection, alerts, blocking, policy changes, multi-tenancy and clustering.

## Current baseline

| ID | Existing evidence and limits |
| --- | --- |
| R1 | Two Agents report every second after adjacent snapshots in isolated networks. Independent physical hosts still need verification. |
| R2 | Process names, PIDs, addresses and listeners depend on permissions. Ambiguous ownership stays unknown. |
| R3 | Reverse endpoint pairs correlate across hosts. Separate client ports remain distinct. Addresses must match directly. |
| R4 | Stable connections pass directional deduplication and replay checks. Single-sided and differing counts are marked. |
| R5 | One link per host pair, stable layout under rate changes and selectable isolated nodes. |
| R6 | Node and link details include paginated flows beyond 100. |
| R7 | SSE reconnects and preserves selection. Missing reports clear rates. The browser keeps 60 windows, a top 100 preview, discrepancy metrics and narrow-screen selectors. |
| R8 | Five-node demo, isolated TCP verification and simulated load tests are available. The [guest prototype](handoff.md) runs separately from the shipping Agent. |
