# Server history verification

Run from the repository root on Linux with the [development tools](../docs/development.md). Use new disposable directories for every run. Keep loopback ports 19301 and 19302 free. No Agents or external hosts are needed.

```sh
moon run build.mbtx -- test
moon run build.mbtx -- build
moon run lab/history.mbtx -- "$PWD/.local/history-http"
mkdir .local/history-load
LIBRARY_PATH="$PWD/.local/storage" LD_LIBRARY_PATH="$PWD/.local/storage" INSIGHT_LAB_DIR="$PWD/.local/history-load" moon test server --target native --release
```

The [HTTP test](history.mbtx) starts the packaged Server and synthetic JSON benchmark, submits five concurrent GETs approximately every 300 ms, checks the live SSE and committed byte totals, force-stops the process and verifies the same window after restart. Results include API transfer and SSE parsing on loopback. They exclude rendering and physical network latency. The management listener is private to the test.

## Linux x86_64 loopback

Intel i7-6700K, MoonBit Native release, DuckDB 1.5.6. One run, 14 rounds per shape, first two omitted from the following latency summaries. Other local jobs including an independent storage load were active.

| Hosts | Paired flows | POST median / max ms | SSE median / max ms |
| ---: | ---: | ---: | ---: |
| 2 | 10 | 1 / 1 | 670 / 686 |
| 10 | 1,000 | 6.5 / 9 | 673.5 / 682 |
| 40 | 10,000 | 64.5 / 95 | 785.5 / 812 |
| 50 | 10,000 | 57 / 65 | 782 / 800 |

The 845 interleaved API requests returned P95 41 ms. Sampled Server RSS reached 150 MiB. The last status reported zero dropped windows and an empty queue. The recovered window had 12,800,000 unique bytes. A separate missing-directory trial kept the snapshot endpoint available, then caught up when the directory became writable. A cross-compiled Server with the ARM64 shared library also served status and overview under QEMU user mode. The guest CI checks exercise the Agent. Physical ARM64 timing remains unmeasured.

## Storage load

The [release fixture](../server/load_wbtest.mbt) uses synthetic post-correlation records with the production encoder, Appender, commit, minute rolls and expiration. It bypasses HTTP and the bounded queue. Every sample times one complete commit, excluding generation and separate scheduled maintenance. The timer uses millisecond resolution. RSS samples follow maintenance. Process write_bytes deltas exclude close and cannot estimate flash wear directly. Identity strings are regular and compressible. Five and ten second grouping is experimental and can exceed the production queue budget.

An exploratory comparison of 30 standard slots under the original checkpoint setting produced 113 ms write P95. With a 64 MiB checkpoint threshold, separate 30-slot trials at 1, 5 and 10 seconds per transaction returned 29, 95 and 171 ms respectively. Only 6 and 3 samples contributed to the latter two figures. They are directional observations. Use the longer default-cadence run to evaluate checkpoint tails.

| Active / closures per slot | Relationships | Simulated seconds | Commit period s | Commit P95 / max ms | Sampled RSS MiB | Process ranking ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 / 0 | 1,000 | 1,920 | 1 | 30 / 824 | 231 | 56 |
| 10,000 / 0 | 1,000 | 30 | 5 | 80 / 80 | 168 | 7 |
| 10,000 / 0 | 1,000 | 30 | 10 | 170 / 170 | 208 | 7 |
| 1,000 / 0 | 100 | 30 | 1 | 12 / 12 | 119 | 6 |
| 10,000 / 0 | 10,000 | 30 | 1 | 50 / 277 | 236 | 19 |
| 10,000 / 5,000 | 1,000 | 30 | 1 | 33 / 34 | 208 | 7 |
| 50,000 / 0 | 10,000 | 5 | 1 | 89 / 89 | 197 | 11 |

The 1,920-slot run took 122.067 s. It verified 3 million retained flow rows, 1,800 seconds and 32 global minutes. Process write volume reached 2,860,196 KiB (about 1.45 MiB per simulated second). The main file alone measured 15,740,928 bytes at second 300 and 32,518,144 at second 1,800. File growth and single-commit spikes need longer observation. The ranking column is one query over the available 30-minute range after ingestion. The closure fixture repeats a shaped batch and does not generate real TCP churn.

The tests advance logical time for the 24-hour boundary. Continuous 24-hour operation, disk exhaustion, physical ARM64 throughput, power failure and hard RSS ceilings remain unverified. The performance samples describe this machine and workload only.
