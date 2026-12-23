# History storage lab

This standalone MoonBit Native module uses synthetic IDs and counters. The Agent, Server and release build do not import it. [Measured results](results.md) cover Linux on one x86_64 host and an ARM64 compatibility check.

## Reproduce on x86_64 Linux

Use the SDK pinned by [Verify](../../.github/workflows/verify.yml), a C compiler, gh, unzip, GNU coreutils and a local filesystem with several GiB free. Start at the repository root. Each run creates a **new** output directory and fails if it already exists. Use a fresh name for repeats.

```sh
export LAB="$PWD/.local/storage"
mkdir -p "$LAB"
gh release download v1.5.6 -R duckdb/duckdb -p libduckdb-linux-amd64.zip -D "$LAB"
echo "b845005f5132a7d8180057c35e14a7626632258782f871a90861b19c1c03841b  $LAB/libduckdb-linux-amd64.zip" | sha256sum -c -
unzip "$LAB/libduckdb-linux-amd64.zip" duckdb.h libduckdb.so -d "$LAB"
cd lab/storage
export CPATH="$LAB" LIBRARY_PATH="$LAB" LD_LIBRARY_PATH="$LAB"
moon update
moon check --target native
moon run compare.mbtx -- smoke "$LAB/smoke"
moon run compare.mbtx -- main "$LAB/main"
moon run compare.mbtx -- week "$LAB/week"
```

The runner builds release executables and launches each in its own process. Check that the dependency versions match [moon.mod](moon.mod). The only local C adapter reads Linux process counters. The SQLite binding compiles its bundled SQLite 3.45.1. DuckDB requires the matching shared library at runtime.

## ARM64 compatibility

Run after the x86_64 release build in the same directory. Use an AArch64 Linux cross compiler, target libc and libstdc++, and QEMU user mode. Adjust ARM_ROOT to the target runtime prefix. CC, ARM_FLAGS (space-separated compiler arguments) and QEMU override the defaults for a custom sysroot or Clang. Unset the x86_64 build paths for cross compilation.

```sh
gh release download v1.5.6 -R duckdb/duckdb -p libduckdb-linux-arm64.zip -D "$LAB"
echo "b72ed9f05003f5e9d2015f7ceada6416b377d9dd33169cdde3c9e33897856eee  $LAB/libduckdb-linux-arm64.zip" | sha256sum -c -
export ARM_LIB="$LAB/arm" ARM_ROOT=/usr/aarch64-linux-gnu
unzip "$LAB/libduckdb-linux-arm64.zip" duckdb.h libduckdb.so -d "$ARM_LIB"
unset CPATH LIBRARY_PATH LD_LIBRARY_PATH
CC=aarch64-linux-gnu-gcc QEMU=qemu-aarch64 moon run arm.mbtx -- "$LAB/cross"
```

The script recompiles the MoonBit-generated C, runtime and native adapters for ARM64, then runs the smoke scenario and compares query digests. It relies on the pinned SDK's Native output layout.

## Data and workload

Every slot has contiguous IDs starting at zero. A relationship has a service tag, TX and RX byte deltas and active and closed counts. A detail row has a flag and both byte deltas. The generator produces up to 2,048 rows per batch. It starts after identity assignment and correlation. All byte arithmetic here fits signed 64 bits.

- **smoke** fills 300 seconds with 10 relationships and 20 flows each, rolls four seconds and repeats each read twice.
- **main** fills 1,800 seconds with 1,000 relationships per second and adds 10,000 flow rows per second for the last 300 seconds. Another 60 seconds replace the oldest slots, leaving 4.8 million rows.
- **week** fills 10,080 minute slots at 200 relationships each, rolls 60 minutes and retains 2,016,000 rows. This models precomputed trends. It excludes flow detail, downsampling and seven days of elapsed operation.

Each database commits one slot per transaction including expiration. Reads run after ingestion. Query 0 returns the full TX/RX series for ID 7. Query 1 groups service 7 by client ID with separate directional sums. Query 2 ranks the top ten relationships by total bytes with an ID tie-break. Query 3 reads up to 100 flows from 180 seconds before the latest slot. Query 4 checks counts and time bounds. The harness checks a 5 billion byte spike in main and week, exact repeatability and database results after clean close and reopen. It expects empty rings on recreation. It compares result lengths and rolling 64-bit checksums across processes. These checks cover the selected outputs only.

## Layouts

| Executable | Write and read path |
| --- | --- |
| ram | MoonBit fixed-width column arrays in bounded rings, direct offsets for known dense IDs, scans for groups and rankings |
| lite | moonbitstack/moonsqlite and moondb 0.5.0, prepared row inserts, WITHOUT ROWID primary key (ts,id), secondary relationship index (tag,ts,id), SQL reads |
| blocks | Same SQLite binding, one little-endian BLOB per batch keyed by (ts,base), 24 bytes per detail and 32 per relationship. MoonBit decodes and aggregates rows |
| duck | f4ah6o/duckdb 0.9.1, vector appender flushed per slot, SQL queries without explicit indexes, one worker and 512 MiB engine memory setting |

Both SQLite layouts use WAL, synchronous NORMAL and a 32 MiB page cache setting. DuckDB uses its default persistence settings. Durability settings and cache policies differ. These are end-to-end adapter comparisons. Memory includes the process and shared library resident pages but excludes the filesystem cache outside the process.
