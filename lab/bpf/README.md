# TCP lifecycle lab

[Issue 1](https://github.com/openlepus/openlepus-insight/issues/1) covers the isolated [guest lab](guest.mbtx). The Agent still uses snapshots. No deployment or change to the report protocol is part of this milestone.

| Guest kernel | x86_64 KVM | ARM64 QEMU emulation | UID 0 restricted to CAP_BPF + CAP_PERFMON |
| --- | --- | --- | --- |
| Ubuntu 5.15.0-217-generic | Pass | Pass | Attach succeeded on both |
| Debian 6.1.0-50-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |
| Alpine 6.6.142-0-virt | Pass | Pass | Attach succeeded on both |
| Debian 6.12.117+deb13-cloud | Pass | Pass | kprobe attach denied on both (EACCES) |

Pass requires privileged CO-RE load and attachment, real TCP, correct observations, cleanup and expected negative tests. The restricted probe records kernel-dependent policy separately. UID 65534 could not create the ring map. A deliberately unavailable target BTF path failed relocation with ENOENT. This simulates missing input on BTF-enabled guests. Reproduce with the [guest instructions](../../docs/development.md#tcp-lifecycle-guest-lab). Local tools used Clang 23, libbpf 1.1.2 and the pinned MoonBit SDK. Use BPF ISA v2. ARM64 5.15 rejected newer atomic fetch-add instructions with error 524.

## Observations

- Each run used two IPv4 loopback connections with separate client and accepting processes. Both transferred 4,096 bytes to the server and 2,048 back. Four establishment transitions and four terminal samples matched PIDs and reversed ports. No reported drops occurred during these transfers. With a single owner slot, one additional transfer produced exactly one failed insertion.
- For the first connection, the existing Agent INET_DIAG cursor read 1,024 received bytes. The accepted socket's cookie matched the terminal event. The [MoonBit delta](accounting.mbt) charged the remaining 3,072 bytes. Replaying the terminal value and the stale baseline charged zero.
- The second connection closed without any diagnostic snapshot. Both cookies were zero on the tested guests. The guest-only probe follows the socket pointer during its lifetime and deletes the entry at destruction. Production needs an instance ID independent of raw pointers and lazy cookies.
- Reading skc_num only at destruction lost the local port. Capture ports on departure from ESTABLISHED. In these orderly exchanges the raw active TX/RX counters were 4,098/2,049 and passive counters 2,049/4,097. The fixture accounts for SYN and FIN sequence space using its known handshake. Do not generalize the offsets to resets, half-closes or arbitrary TCP paths.
- The existing namespace lab passed twelve real transfers, 30 MiB raw and 15 MiB unique. Its two nodes share a host kernel and /proc. The eBPF guest tests use one isolated kernel per run. Neither setup measures physical system performance.

## Limits

The probe is scoped to a disposable guest and uses global tracing there. Production integration still needs network namespace filtering, IPv6, PID and tuple reuse, owner changes, RST and delayed destruction handling, bounded continuous consumption, ring saturation and recovery. Detect actual attach permissions rather than granting broad capabilities on failure. Real hardware, minimum service privileges and capacity budgets remain unverified.

## MoonBit binding regression

[Issue 3](https://github.com/openlepus/openlepus-insight/issues/3) repeated all eight guest combinations above with the [internal binding](libbpf/binding.mbt) and [MoonBit checks](guest.mbt). The restricted results were unchanged. The generated skeleton owns the embedded ELF, maps and links. Load and attach through libbpf, borrow maps until skeleton teardown, check ring creation immediately and free the ring before destroying the owner. The callback copies a size-checked sample into a two-slot fixture before returning. No borrowed sample pointer escapes the callback.

The [guest C adapter](guest.c) supplies PID 1, mount and capability operations, forked TCP traffic, skeleton-specific accessors and the sample buffer. The binding is built as a separate native package by the guest script. It is deliberately limited to this lab and does not add a libbpf dependency to the snapshot Agent.
