# Development and verification

## Current application

On Linux, use MoonBit Native and JS, a C compiler, Linux UAPI headers, Node and GNU Make. The tested CLI is moon 0.1.20261207 with moonbitlang/async 0.22.11. The first build needs registry access. The current application uses native socket snapshots and runs independently of the guest lab.

```bash
make test
make build
```

Checks cover both targets. Release builds place both executables, the web assets, bench and example in dist/. Edit web/index.html at the source and rebuild and restart the Server after UI changes. Keep dist/, _build/, .mooncakes/ and .local/ out of version control.

## Milestone 1 guest lab

[Evidence and integration limits](handoff.md) accompany the [prototype](../lab/bpf/guest.c). It runs as PID 1 with a lab marker in a disposable initramfs. QEMU has no external NIC or host disk. Only the guest brings up its loopback interface, mounts tracefs, loads modules and attaches probes.

Use the pinned SDK and bundled native core from the [verification workflow](../.github/workflows/verify.yml). The build uses Clang with BPF support, bpftool, static libbpf, libelf and zlib development files, cpio, a target C compiler and QEMU. Set MOON_HOME if the SDK lives outside ~/.moon. Supply a trusted target kernel with BTF, tracing, BPF, initramfs and TCP diagnostics. Extract distribution packages into a private directory. Supply matching decompressed inet_diag.ko and tcp_diag.ko via MODULES when modular. Omit MODULES for built-in diagnostics.

From the repository root, set KERNEL to the x86_64 boot image and MODULES to the space-separated module paths. The default BPF include path uses Debian multiarch layout. Override BPF_FLAGS, BPFTOOL and GUEST_FLAGS for a private sysroot.

```bash
make -f lab/bpf/Makefile run KERNEL="$KERNEL" MODULES="$MODULES"
```

For ARM64 use a raw Linux Image, the ARM64 modules and a matching static toolchain. The CI workflow extracts Debian cloud kernels and exercises both guests. The cross compiler needs target libbpf, libelf and zlib archives.

```bash
make -f lab/bpf/Makefile run ARCH=arm64 CC=aarch64-linux-gnu-gcc \
  GUEST_FLAGS="-idirafter /usr/include -L/usr/lib/aarch64-linux-gnu" \
  QEMU=qemu-system-aarch64 MACHINE="-machine virt -cpu max" CONSOLE=ttyAMA0 \
  KERNEL="$ARM_IMAGE" MODULES="$ARM_MODULES"
```

Use separate output directories or clean the lab build when changing compiler settings. The Makefile builds a CO-RE object, embeds the generated skeleton, compiles the MoonBit foreign library and links the Agent's real diagnostic cursor into a static guest init. It checks for INSIGHT_LAB_PASS in .local/bpf/<arch>/serial.log. Missing-target BTF errors are deliberate. A restricted kprobe denial is reported separately from the mandatory successful privileged attachment.

## Deployment and verification plan

The [hybrid collector](architecture.md) will embed its BPF object to avoid compiling on user machines. Validate static linkage and redistribution terms before packaging. Verify x86_64 and ARM64 on Linux 5.15, 6.1, 6.6, 6.12 and vendor configurations. Record CPU, kernel, BTF, distribution, workload and actual capabilities. Check real cross-architecture Agent reports as well as the guest probe. See [libbpf CO-RE](https://docs.kernel.org/bpf/libbpf/libbpf_overview.html).

Compare restricted Native, controlled administrator and least-privilege systemd deployments. Start tracing tests with CAP_BPF and CAP_PERFMON. Check perf policy, tracefs access, memory limits, LSM, lockdown, cross-user /proc access and which privileges can be dropped after initialization. Validate auto fallback, strict hybrid failure, disabled optional features and cleanup on attach failure or restart. See [capabilities](https://man7.org/linux/man-pages/man7/capabilities.7.html) and [descriptor access](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html).

Test IPv4, IPv6, loopback, mixed collectors, existing sockets, failed connects, same-window opens and closes, FIN, RST, delayed destruction, replay, reordered snapshots, tuple and PID reuse, inherited and transferred descriptors, restarts and clock skew. Test ring exhaustion separately from map overflow, validate recorded gaps and reconciliation. Exercise old and new uploads, reordered fragments, missing fragments, conflicts and reconnects. See [ring buffer behavior](https://docs.kernel.org/bpf/ringbuf.html).

## Capacity and performance targets

These are provisional budgets. For C connection records per second including closures and R distinct process/service relationships per second, estimate two packed regions at `300 × C × 24 + 1800 × R × 32` bytes. At C = 10,000, raising R from 1,000 to 10,000 increases payload from about 124 to 618 MiB. Another 5,000 short connections per second at 24 B plus 64 B identity each add about 126 MiB over five minutes. Measure host/process totals, dictionaries, indexes, runtime, fragment queues and in-flight reads separately.

Compare identical workloads with the Agent disabled, Native and Hybrid. Record throughput and P50/P95/P99 latency, single-core CPU share, RSS, BPF execution count and time, kernel memory, lost events, unknown owners, scan time and upload bytes. Record churn and descriptor count. Trial 4–8 MiB rings in the production design. The lab uses a smaller fixture.

| Local connections | Agent CPU | RSS | BPF memory | Scan P95 | Throughput loss |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | ≤1% | ≤32 MiB | ≤16 MiB | ≤30 ms | <1% |
| 10,000 | ≤3% | ≤64 MiB | ≤32 MiB | ≤100 ms | <2% |

Target zero lost events under normal load and stable counts matching Native. Add 50,000 and 100,000 sockets, 1,000/5,000/10,000 new connections per second, sustained 1 Gbps and optional 10 Gbps tests. Measure resource recovery over multiple retention cycles including slow clients.

Test one NAS, typical 5–50 hosts, 1,000–10,000 flows and 1–5 viewers, extending to 100 hosts and 50,000 flows. Compare bytes per SSE window and concurrent subscribers. Target one-second refresh, P95 ≤1 s from window end to browser receipt and for typical history queries, and 3–5 s to detect Agent impairment. Validate independently on physical hosts.

## User acceptance cases

- **Homelab**. Follow the [NAS guide](../README.md#headless-linux-nas). Transfer from a bridged VM. With only the NAS Agent expect one-sided traffic and an unknown remote owner. Add the VM Agent and verify both owners and one count when addressing and permissions allow.
- **Operations**. Stop the database Agent for ten seconds during a transfer. Keep visible application-side counts and mark database ownership unknown. Recover one paired link. Replay the gap with its original status.
- **Database operators**. Send 1 MiB to the database and return 8 MiB. Database TX remains 8 MiB and unique bytes 9 MiB from either view. Check [peak attribution and service filters](requirements.md) at three and ten minutes, detail pressure, five- and thirty-minute expiry, restart and return to live. Verify unauthenticated data access is blocked once login ships.

## Existing verification

1. Nine Native and two JS tests cover ownership, dual-stack addressing, single and paired counters, cutoff, conflicts, loopback, reversal, 110 flows, layout and escaping.
2. Run the five-node demo. Check nginx and 443 on the gateway, two flows to svc-01 on 8080 with changing rates, and postgres on 5432 via narrow-screen selection of store-db. See [host](node.png) and [mobile](mobile.png).
3. The existing isolated two-node test needs unprivileged user and network namespaces, veth, unshare, /usr/bin/ip, curl and jq. The final command should return true.

```bash
make lab > /tmp/insight-lab-output.txt
sed -n 's/^data: //p' /tmp/insight-lab-output.txt | jq -se '
  [.[] | select(.unique != "0")] |
  length == 12 and all(
    (.hosts | length) == 2 and (.links | length) == 1 and
    .raw == "2621440" and .unique == "1310720" and
    .links[0].ab == "1048576" and .links[0].ba == "262144" and
    (.hosts[1].ports[0] | contains("18080")) and
    (.links[0].flows[0].a | contains("mesh-client")) and
    (.links[0].flows[0].b | contains("mesh-server"))
  )'
```

Two Agents, one Server and an SSE client observe real TCP over veth. Twelve rounds yield 30 MiB raw and 15 MiB unique. They share a kernel and /proc.

## Existing load baseline

From dist/ start the local Server as in the README and run ./bench with the same token. Keep ports 19301 and 19302 free of unrelated workloads and stop example and other Agents. Synthetic endpoints submit concurrent reports through the real Server. The benchmark verifies SSE window, hosts, connection count and bytes.

[Linux x86_64 loopback samples](benchmark.csv) use 14 rounds per load, discarding rounds 0 and 1. Times in milliseconds.

| Nodes | Rows/s | Pairs | POST median / max | SSE median / max |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 20 | 10 | 0.5 / 1 | 674.5 / 682 |
| 10 | 2,000 | 1,000 | 8 / 20 | 678.5 / 699 |
| 40 | 20,000 | 10,000 | 69.5 / 77 | 712 / 746 |

POST excludes generation. SSE includes the 650 ms wait and parsing. The largest test has 20 host pairs and 10,000 flows. Physical latency, rendering thousands of links, concurrent viewers and endurance need separate measurements. Keep only sanitized aggregates.
