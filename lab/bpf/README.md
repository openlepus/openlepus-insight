# TCP lifecycle lab

[Issue 1](https://github.com/openlepus/openlepus-insight/issues/1) covers the isolated [guest lab](guest.mbtx). [Issue 5](https://github.com/openlepus/openlepus-insight/issues/5) reuses the integrated Agent probe and binding in the same matrix.

| Guest kernel | x86_64 KVM | ARM64 QEMU emulation | UID 0 restricted to CAP_BPF + CAP_PERFMON |
| --- | --- | --- | --- |
| Ubuntu 5.15.0-217-generic | Pass | Pass | Attach succeeded on both |
| Debian 6.1.0-50-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |
| Alpine 6.6.142-0-virt | Pass | Pass | Attach succeeded on both |
| Debian 6.12.117+deb13-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |

Pass requires privileged CO-RE load and attachment, real TCP, correct observations, cleanup and expected negative tests. The restricted probe records kernel-dependent policy separately. UID 65534 could not create the ring map. A deliberately unavailable target BTF path failed relocation with ENOENT. This simulates missing input on BTF-enabled guests. Reproduce with the [guest instructions](../../docs/development.md#tcp-lifecycle-guest-lab). Local tools used Clang 23, libbpf 1.1.2 and the pinned MoonBit SDK. Use BPF ISA v2. ARM64 5.15 rejected newer atomic fetch-add instructions with error 524.

## Original snapshot comparison

- Each run used two IPv4 loopback connections with separate client and accepting processes. Both transferred 4,096 bytes to the server and 2,048 back. Four establishment transitions and four terminal samples matched PIDs and reversed ports. No reported drops occurred during these transfers. With a single owner slot, one additional transfer produced recorded insertion failures (both establishment and teardown can retry).
- For the first connection, the existing Agent INET_DIAG cursor read 1,024 received bytes. The accepted socket's cookie matched the terminal event. The [MoonBit delta](accounting.mbt) charged the remaining 3,072 bytes. Replaying the terminal value and the stale baseline charged zero.
- The second connection closed without any diagnostic snapshot. Both cookies were zero on the tested guests. The integrated probe distinguishes short connections using timestamps and endpoints.
- Reading skc_num only at destruction lost the local port. Capture ports on departure from ESTABLISHED. In these orderly exchanges the raw active TX/RX counters were 4,098/2,049 and passive counters 2,049/4,097. The fixture accounts for SYN and FIN sequence space using its known handshake. Do not generalize the offsets to resets, half-closes or arbitrary TCP paths.
- The existing namespace lab passed twelve real transfers, 30 MiB raw and 15 MiB unique. Its two nodes share a host kernel and /proc. The eBPF guest tests use one isolated kernel per run. Neither setup measures physical system performance.

## MoonBit binding regression

[Issue 3](https://github.com/openlepus/openlepus-insight/issues/3) repeated all eight guest combinations above with the [internal binding](../../agent/libbpf/binding.mbt) and [MoonBit checks](guest.mbt). The restricted results were unchanged. The generated skeleton owns the embedded ELF, maps and links. Load and attach through libbpf, borrow maps until skeleton teardown, check ring creation immediately and free the ring before destroying the owner. The callback copies a size-checked sample into a two-slot fixture before returning. No borrowed sample pointer escapes the callback.

The [guest C adapter](guest.c) supplies PID 1, mount and capability operations, forked TCP traffic, skeleton-specific accessors and the sample buffer. The binding is built as a separate native package by the guest script. The same binding is linked by the release Agent.

## Integrated Agent

Both guest targets run the shared CO-RE probe, MoonBit binding, diagnostic cursor and guest checks. They exercise namespace exclusion, map overflow, ring saturation and recovery. The x86_64 guest additionally runs the release Agent against a local HTTP receiver. It compares Native and Hybrid between snapshots, checks IPv4, IPv6 and reset traffic, denies privileges for auto and strict startup and compares the retried body after HTTP 503. The ARM64 guest uses a static test harness. Service-level minimum permissions and physical hosts remain unverified.

## Short workload comparison

Two Ubuntu 5.15 x86_64 KVM trials used four one-second rounds per load after warmup. Each loopback pair contributes two local sockets. CPU is Agent process time divided by elapsed time on one core. Peak RSS is from wait4. Body sizes sum successful request payloads per window, excluding HTTP headers. Hybrid can also observe the upload connections.

| Sockets | Mode | CPU range | Latest peak RSS (KiB) | Latest maximum scan (ms) | Latest body (kB) | Parts |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 1,000 | Native | 1.5–2.0% | 5,584 | 29 | 136 | 1 |
| 1,000 | Hybrid | 2.7–3.1% | 14,044 | 28 | 136 | 1 |
| 10,000 | Native | 7.6–8.7% | 18,816 | 80 | 1,357 | 5 |
| 10,000 | Hybrid | 7.8–8.8% | 28,068 | 85 | 1,360 | 5 |

At 10,000 sockets the last guest recorded 349 tracing program calls in 440,669 ns in aggregate and 4,456,448 bytes of owner map memlock. Ring fdinfo reported zero despite a configured 4 MiB buffer. Total kernel memory remains unmeasured. One unknown owner appeared in the first Hybrid round of each load.

A separate burst ran 1,000 sequential connections between snapshots with 1,024 bytes out and 512 back. In the last trial P50/P95/P99 times in microseconds were 54/76/100 without collection, 37/44/53 for Native and 66/235/382 for Hybrid. Native reported no closed rows. Hybrid reported 2,002 including both sides of an upload, zero unknown owners, drops or map failures and 471,038 bytes of JSON. Timing varied substantially between trials. These samples establish functional coverage and identify CPU and upload costs. They cannot establish sustained throughput, latency impact or physical capacity.
