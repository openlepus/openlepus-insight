# Development and verification

## Current application

On Linux x86_64 or ARM64, use MoonBit Native and Wasm-GC, GCC, Linux UAPI headers, Clang with BPF support, bpftool and the static development archives for libbpf, libelf and zlib. The tested CLI is moon 0.1.20261207 with moonbitlang/async 0.22.11. Install curl, sha256sum, unzip and patchelf. The first build needs registry access and downloads DuckDB 1.5.6 from its upstream GitHub release. The build verifies the architecture-specific archive digest before extraction. Both commands below generate _build/probe/trace.skel.h before compiling the Agent. For private toolchains set CPATH, LIBRARY_PATH, BPFTOOL and BPF_FLAGS. Running the Agent needs no compiler or external BPF object.

```bash
moon run build.mbtx -- test
moon run build.mbtx -- build
```

Checks cover both targets. Release builds place both executables, the web assets, bench and example in dist/. Edit the components in web/ and rebuild and restart the Server after UI changes. Keep dist/, _build/, .mooncakes/ and .local/ out of version control.

## TCP lifecycle guest lab

[Evidence and integration limits](../lab/bpf/README.md) accompany the [test harness](../lab/bpf/guest.mbt). It runs as PID 1 with a lab marker in a disposable initramfs. QEMU has no external NIC or host disk. Only the guest brings up its loopback interface, mounts tracefs, loads modules and attaches probes.

Use the pinned SDK and bundled native core from the [verification workflow](../.github/workflows/verify.yml). The build uses Clang with BPF support, bpftool, static libbpf, libelf and zlib development files, cpio, a target C compiler and QEMU. Set MOON_HOME if the SDK lives outside ~/.moon. Supply a trusted target kernel with BTF, tracing, BPF, initramfs and TCP diagnostics. Extract distribution packages into a private directory. Supply matching decompressed inet_diag.ko and tcp_diag.ko via MODULES when modular. Omit MODULES for built-in diagnostics.

From the repository root, set KERNEL to the x86_64 boot image and MODULES to the space-separated module paths. The default BPF include path uses Debian multiarch layout. Override BPF_FLAGS, BPFTOOL and GUEST_FLAGS for a private sysroot.

```bash
KERNEL="$KERNEL" MODULES="$MODULES" moon run lab/bpf/guest.mbtx -- run
```

Run the release build first. For ARM64 use a raw Linux Image, the ARM64 modules and a matching static toolchain. The CI workflow extracts Debian cloud kernels and exercises both guests. The cross compiler needs target libbpf, libelf and zlib archives.

```bash
AGENT_LAB=1 ARCH=arm64 CC=aarch64-linux-gnu-gcc \
  GUEST_FLAGS="-idirafter /usr/include -L/usr/lib/aarch64-linux-gnu" \
  QEMU=qemu-system-aarch64 MACHINE="-machine virt -cpu max" CONSOLE=ttyAMA0 \
  KERNEL="$ARM_IMAGE" MODULES="$ARM_MODULES" moon run lab/bpf/guest.mbtx -- run
```

The ARM64 guest cross-compiles the generated release Agent C translation unit with the target skeleton, MoonBit runtime sources, async stubs and static libraries. This tests the full application under emulation. For the x86_64 release Agent, run the application build first and add AGENT_LAB=1 to the x86_64 guest command. This includes the executable and matching host glibc libraries. Set CHURN=1 as well for the optional workload comparison. Add PROFILE=1 for stage timings in microseconds. Outside the guest, OPENLEPUS_INSIGHT_PROFILE=1 enables the same diagnostic logs. Disable profiling when comparing CPU. For local KVM use MACHINE="-machine q35,accel=kvm -cpu host". Keep raw serial logs private.

The MBTX script rebuilds each time in an architecture-specific directory. It builds a CO-RE object, embeds the generated skeleton, compiles the MoonBit foreign library and links the Agent's real diagnostic cursor into a static guest init. It checks for INSIGHT_LAB_PASS in .local/bpf/<arch>/serial.log. Missing-target BTF errors are deliberate. A restricted kprobe denial is reported separately from the mandatory successful privileged attachment.

## Existing verification

1. Native and Wasm-GC tests cover lifecycle reconciliation, loss recovery, retry fragments, ownership, dual-stack addressing, single and paired counters, cutoff, conflicts, loopback, reversal, 110 flows, layout, procfs parsing and untrusted labels.
2. Run the five-node demo. Check nginx and 443 on the gateway, two flows to svc-01 on 8080 with changing rates, and postgres on 5432 via narrow-screen selection of store-db. Click the peak, use the left arrow, then drag a 22-second range. Expand the flow list and page past record 100. Select the orders to postgres relationship and verify its service clients. Check that reconnect retains the selection and that returning to live restores the latest rates.
3. The existing isolated two-node test needs unprivileged user and network namespaces, veth, unshare, /usr/bin/ip, curl and jq. The final command should return true.

```bash
moon run build.mbtx -- lab > /tmp/insight-lab-output.txt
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

One compact Agent and one JSON Agent, one Server and an SSE client observe real TCP over veth. Twelve rounds yield 30 MiB raw and 15 MiB unique. They share a kernel and /proc.

## Historical snapshot Server baseline

From dist/ start the local Server as in the README and run ./bench with the same token. Keep ports 19301 and 19302 free of unrelated workloads and stop example and other Agents. Synthetic endpoints submit concurrent reports through the real Server. The benchmark verifies SSE window, hosts, connection count and bytes.

[Linux x86_64 loopback samples](benchmark.csv) use 14 rounds per load, discarding rounds 0 and 1. Times in milliseconds.

| Nodes | Rows/s | Pairs | POST median / max | SSE median / max |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 20 | 10 | 0.5 / 1 | 674.5 / 682 |
| 10 | 2,000 | 1,000 | 8 / 20 | 678.5 / 699 |
| 40 | 20,000 | 10,000 | 69.5 / 77 | 712 / 746 |

POST excludes generation. SSE includes the 650 ms wait and parsing. The largest test has 20 host pairs and 10,000 flows. Physical latency, rendering thousands of links, concurrent viewers and endurance need separate measurements. Keep only sanitized aggregates.

## Workspace measurements

Append `#profile` to the local dashboard URL and reload for a rolling 60-update p95. It includes summary decoding, Wasm state changes, DOM writes and forced layout on visible updates. It excludes network delivery and final paint. Nothing is uploaded.

For simultaneous readers, stop the demo and run `INSIGHT_SUMMARY_LOAD=1 moon run lab/history.mbtx -- "$PWD/.local/workspace-run"` with a new output directory. Load the dashboard once during the run. In addition to the original full-frame client, four native clients read and validate summaries, while the dashboard is a fifth summary subscriber. The client benchmark excludes two warm-up windows per load and includes the 650 ms settlement delay. History traffic uses five concurrent queries per cycle. Only use an isolated loopback instance.

One x86_64 development run with synthetic reports produced 691, 682, 768 and 811 ms p95 summary receipt across the native clients at 2, 10, 40 and 50 hosts respectively (48 samples per load). Both larger loads had 10,000 paired connections. Across 835 history reads the p95 was 58 ms and sampled peak Server RSS was 128 MiB. No dropped windows were reported. The last committed detail page matched after restart. The in-app browser reported 32.3 ms p95 over 52 mixed-load updates before subsequent layout and listener changes. These measurements do not represent five rendering browsers, physical hosts, a fully populated 24-hour store or a paint deadline.

## Independent history storage experiment

See the [MoonBit storage lab](../lab/storage/README.md) for isolated Linux benchmarks, dependency setup and results. The Server now bundles DuckDB in dist/lib. Keep this directory beside the Server. The Agent is independent.

For embedded storage, repeated concurrent HTTP reads, isolated disk exhaustion and forced restart checks, see [Server history verification](../lab/history.md).

## Source inventory

Run `moon run lab/sources.mbtx` at the root to count tracked physical lines including blanks and comments. Pass a revision with `-- db5ec38` to reproduce the M3 baseline. The application includes kernel probes, headers and browser assets. Tests, lab fixtures, examples, benchmarks and MBTX scripts are counted separately. Generated output and dependencies are outside the tracked source set.

The [network fixture](../lab/verify/main.mbt) coordinates namespaces, test processes, barriers and the traffic schedule in MoonBit. Its [native helpers](../lab/verify/fixture.c) implement fork, socket operations, clock waits and namespace primitives. The fixture uses an in-memory history database. The Agent controls ring ownership in MoonBit and joins the native polling thread before releasing the ring. The callback stays on the native side.
