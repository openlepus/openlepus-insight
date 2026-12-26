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

These M3 samples describe this machine and workload only.

## M3.7 verification

Run the release fixture above for the same 1,920-slot shape and a sparse 48-hour simulation. For sustained traffic, repeat the HTTP fixture on a single Server. Each round submits 56 one-second windows. Use a fresh path and leave ports 29451 and 29452 free for the independent [disk test](pressure.mbtx). It needs Linux user and private mount namespaces, util-linux and coreutils.

```sh
INSIGHT_ROUNDS=3 moon run lab/history.mbtx -- "$PWD/.local/history-repeat"
moon run lab/pressure.mbtx -- "$PWD/.local/history-full"
moon run lab/sources.mbtx -- db5ec38
moon run lab/sources.mbtx
```

### Write volume and retention

The encoder reuses previously committed socket fields. Both runs below use one transaction per second, the same 64 MiB checkpoint threshold and explicit checkpoints every 300 simulated seconds. The M3.7 runs overlapped other local work including HTTP traffic. Commit timing excludes maintenance. The WAL maximum is sampled after maintenance and may miss shorter peaks.

| Revision / trial | Process writes KiB | Commit P95 / max ms | Maintenance max ms | Main file at 1,800 s, bytes | WAL sampled peak bytes | Sampled RSS MiB | Ranking ms | Elapsed s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| M3 | 2,860,196 | 30 / 824 | unmeasured | 32,518,144 | unmeasured | 231 | 56 | 122.067 |
| M3.7 A | 1,662,252 | 24 / 443 | 787 | 33,304,576 | 67,077,956 | 236 | 82 | 106.556 |
| M3.7 B | 1,650,700 | 26 / 239 | 1,020 | 33,566,720 | 67,077,956 | 243 | 63 | 103.314 |

Both trials verified 3,000,000 retained details totaling 441,000,000 bytes, 1,800 one-second windows and 32 global minute buckets. Main-file space at the last checkpoint did not fall in proportion to process writes. The maximum maintenance measurement includes expiration, aggregation and explicit checkpoint work. M3 did not isolate these costs. The data cannot establish a reduction in checkpoint time alone.

The sparse run committed 576 observations at five-minute intervals over 48 simulated hours. Every four simulated hours it checked one remaining flow, six relationship rows and up to 288 observed global minutes in the trailing day. At all twelve checks the main file held 3,158,016 bytes and sampled RSS ranged from 104 to 124 MiB. Missing minutes stayed absent.

### Fault and recovery tests

Three consecutive HTTP rounds on one Server took 172.161 seconds before forced restart. Five concurrent query types returned 840, 730 and 705 responses with per-round P95 of 46, 109 and 114 ms. Peak sampled RSS reached 153 MiB. All three rounds reported zero dropped windows and empty queues. The restarted Server returned the same 12,800,000-byte window and identical first page of detail. An earlier six-round attempt ended with SIGTERM after four completed rounds. That partial run is excluded from recovery measurements.

In a private 16 MiB tmpfs, the fixture fills the remaining blocks after a successful commit. During the 26-second hold, DuckDB failed to write its WAL, snapshot requests still succeeded and the live timestamp advanced. A run reported nine dropped windows at the end of the hold and eleven by recovery. The queue drained two seconds after freeing space. The pre-failure window remained readable. Drops are visible gaps and the exact count depends on timing. This is an actual ENOSPC path on a disposable mount. Separately, the retention test forces the 60-second pressure horizon and verifies the quality marker.

The source inventory at M3 and M3.7 includes tracked tests and automation. Application MoonBit grew from 3,981 to 4,126 lines and C including headers fell from 585 to 561. The browser bridge and CSS remained at 106 lines. Lab, test and tool sources changed from 2,787 to 3,205 MoonBit lines and from 784 to 734 C lines. Overall MoonBit share rose from 82.1% to 84.0%. Counting details are in the [development guide](../docs/development.md#source-inventory).

Continuous 24-hour operation, power failure, physical ARM64 throughput and hard RSS ceilings remain unverified.
