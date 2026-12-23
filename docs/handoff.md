# Milestone 1 handoff

Start with [requirements](requirements.md), [architecture](architecture.md), [development](development.md) and the [Insight project](https://github.com/orgs/openlepus/projects/4). This independent product ships separately from OpenLepus OS. Keep the product overview focused on network workflows. User-facing setup still uses OPENLEPUS_INSIGHT_TOKEN. Update Server and web assets together. The management interface currently lacks login.

## Milestone 1 review

[Issue 1](https://github.com/openlepus/openlepus-insight/issues/1) covers the isolated [guest lab](../lab/bpf/Makefile). The Agent still uses snapshots. No deployment or change to the report protocol is part of this milestone.

| Guest kernel | x86_64 KVM | ARM64 QEMU emulation | UID 0 restricted to CAP_BPF + CAP_PERFMON |
| --- | --- | --- | --- |
| Ubuntu 5.15.0-217-generic | Pass | Pass | Attach succeeded on both |
| Debian 6.1.0-50-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |
| Alpine 6.6.142-0-virt | Pass | Pass | Attach succeeded on both |
| Debian 6.12.117+deb13-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |

Pass requires privileged CO-RE load and attachment, real TCP, correct observations, cleanup and expected negative tests. The restricted probe records kernel-dependent policy separately. UID 65534 could not create the ring map. A deliberately unavailable target BTF path failed relocation with ENOENT. This simulates missing input on BTF-enabled guests. Reproduce with the [guest instructions](development.md#milestone-1-guest-lab). Local tools used Clang 23, libbpf 1.1.2 and the pinned MoonBit SDK. Use BPF ISA v2. ARM64 5.15 rejected newer atomic fetch-add instructions with error 524.

### Observations

- Each run used two IPv4 loopback connections with separate client and accepting processes. Both transferred 4,096 bytes to the server and 2,048 back. Four establishment transitions and four terminal samples matched PIDs and reversed ports. No reported drops occurred during these transfers. With a single owner slot, one additional transfer produced exactly one failed insertion.
- For the first connection, the existing Agent INET_DIAG cursor read 1,024 received bytes. The accepted socket's cookie matched the terminal event. The [MoonBit delta](../lab/bpf/accounting.mbt) charged the remaining 3,072 bytes. Replaying the terminal value and the stale baseline charged zero.
- The second connection closed without any diagnostic snapshot. Both cookies were zero on the tested guests. The guest-only probe follows the socket pointer during its lifetime and deletes the entry at destruction. Production needs an instance ID independent of raw pointers and lazy cookies.
- Reading skc_num only at destruction lost the local port. Capture ports on departure from ESTABLISHED. In these orderly exchanges the raw active TX/RX counters were 4,098/2,049 and passive counters 2,049/4,097. The fixture accounts for SYN and FIN sequence space using its known handshake. Do not generalize the offsets to resets, half-closes or arbitrary TCP paths.
- The existing namespace lab passed twelve real transfers, 30 MiB raw and 15 MiB unique. Its two nodes share a host kernel and /proc. The eBPF guest tests use one isolated kernel per run. Neither setup measures physical system performance.

### Review before Milestone 2

Confirm the hybrid direction with the maintainer. The probe is scoped to a disposable guest and uses global tracing there. Production integration still needs network namespace filtering, IPv6, PID and tuple reuse, owner changes, RST and delayed destruction handling, bounded continuous consumption, ring saturation and recovery. Detect actual attach permissions rather than granting broad capabilities on failure. Real hardware, minimum service privileges and capacity budgets remain unverified. The repository distribution license is pending. Review dependency notices in licenses/ and the kernel program's license declaration before distribution.

## Subsequent work

1. **Hybrid Agent**. Reconcile native and enhanced events, identity and timing, short-flow accounting, loss reports and automatic fallback. Compare ownership against full /proc scans.
2. **Transport and performance**. Preserve JSON compatibility. Measure upload bytes, fragmentation, concurrent subscriptions and recovery before introducing compression or deltas.
3. **Server and history**. Verify both directions across hosts and services. Keep 30 minutes of second-level aggregates and five minutes of details. Expose short-flow budget degradation and verify aggregate conservation.
4. **Web UI**. Implement both topologies, ranking, filters, time navigation, Agent quality and on-demand details. Avoid mixing selection or window generations. P1 duration, cumulative traffic and TCP diagnostics can ship separately.
5. **Delivery**. Check login, least privilege, both architectures, upgrades, independent physical hosts and endurance. Record physical results separately from simulation.

## Entry points

| Area | Files |
| --- | --- |
| Sampling and Linux adapters | agent/main.mbt, agent/collector.mbt, agent/linux.c |
| Prototype | lab/bpf/guest.c, lab/bpf/trace.bpf.c, lab/bpf/accounting.mbt |
| Ingest, windows and deduplication | server/main.mbt, server/merge.mbt |
| Topology and protocol | server/topology.mbt, wire/types.mbt |
| Browser | web/index.html, web/main.mbt, web/layout.mbt, web/topology.mbt |
| Demo and load | example/main.mbt, bench/main.mbt, lab/verify.c |
