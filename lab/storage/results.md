# Storage observations

One release run per [scenario](README.md) on Linux x86_64, Intel Core i7-6700K, MoonBit 1.0.0-rc2+ca74ebe6d. All four layouts agreed on query lengths and checksums. All three disk layouts reproduced the selected results on clean reopen. Recreating the rings lost all history.

## 30 minutes of relationships and five minutes of flows

| Layout | Fill + roll wall / CPU (s) | Peak RSS ingest / overall (MiB) | Roll P50 / P95 (ms) | Written KiB/slot | Closed DB (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| RAM | 0.10 / 0.10 | 144.8 / 145.1 | 0.067 / 0.100 | 0 | — |
| SQLite rows | 12.98 / 10.94 | 38.7 / 75.6 | 21.02 / 38.11 | 1180.9 | 128.4 |
| SQLite blocks | 1.93 / 1.06 | 37.7 / 37.9 | 1.58 / 36.06 | 665.3 | 127.5 |
| DuckDB | 12.97 / 5.32 | 114.4 / 115.6 | 12.01 / 15.06 | 611.0 | 34.3 |

Warm query P95 in milliseconds. The last column times one reopen, all reads and close combined.

| Layout | Series | Service | Top 10 | Flow page | Reopen + reads |
| --- | ---: | ---: | ---: | ---: | ---: |
| RAM | 0.155 | 5.12 | 7.51 | 0.001 | — |
| SQLite rows | 91.08 | 78.83 | 827.84 | 0.076 | 1236.12 |
| SQLite blocks | 23.09 | 30.37 | 29.26 | 0.183 | 77.71 |
| DuckDB | 29.05 | 24.63 | 20.05 | 2.096 | 105.58 |

Direct ring access favors dense, stable IDs. SQLite blocks had the smallest measured peak and moved filtering and ranking into MoonBit. The block write tail was much higher than its median. DuckDB kept SQL access to individual values and produced the smallest file on this regular input. SQLite row queries benefited from keyed detail access but full-window ranking was expensive.

## Seven days of precomputed minute trends

| Layout | Peak RSS (MiB) | Closed DB (MiB) | Roll P95 (ms) | Series P95 (ms) | Top 10 P95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| RAM | 75.3 | — | 0.004 | 0.669 | 7.14 |
| SQLite rows | 79.9 | 72.8 | 4.56 | 132.31 | 2082.24 |
| SQLite blocks | 37.3 | 84.4 | 0.219 | 43.81 | 47.11 |
| DuckDB | 75.6 | 14.8 | 12.00 | 73.51 | 34.30 |

## Interpretation and compatibility

- Load includes generation, open, initial fill and 60 rolling transactions at maximum speed. CPU is process time over that interval. The rolling sample includes expiration. Written KiB/slot divides the change in Linux /proc/self/io write_bytes by 60 and 1,024. This excludes final close and misses deferred work. It cannot predict SSD wear. The closed file size excludes temporary files and WAL peaks.
- Each query has one warm-up and 20 timed repetitions, including conversion to MoonBit values. Percentiles use nearest rank. [Counters](samples.txt) include microseconds, peak KiB, byte counts and checksums. Other host activity, cache effects and checkpoint timing can move the tail.
- x86_64 executables were 0.51 MiB for RAM, about 1.7 MiB for either bundled SQLite layout and 0.63 MiB for DuckDB plus libduckdb.so. The release shared object adds 67.3 MiB on x86_64 and 60.0 MiB on ARM64 before packaging.
- The f4ah6o/duckdb 0.9.1 get_value path truncated the BIGINT spike. Reading raw decimal cells as Int64 passed. An earlier mizchi/sqlite 0.3.2 adapter crashed around reopen under ARM64 emulation with two SQLite builds. The cause is unresolved. The final moonbitstack/moonsqlite adapter passed. All four final smoke runs matched under QEMU AArch64 user mode with a Debian Bookworm sysroot and Clang. Physical ARM64 timings remain unmeasured.
- These runs omit identity dictionaries, churn, missing observations, HTTP, concurrent readers and writers, crash recovery, full unsigned range, endurance and pressure limits. Dense IDs and repeated values affect both compression and lookup cost. Results apply to these implementations and settings only.
