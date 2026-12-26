# OpenLepus Insight

[简体中文](README_zh_CN.md)

OpenLepus Insight is a standalone TCP monitor for small businesses and homelabs. It combines reports from Linux hosts into a live map. Use it to find out which hosts are talking, which processes and ports are involved, and how much data moves in each direction every second.

Select a host to see processes and listeners. Select a link to inspect both directions. Open connection details to freeze a second and page through retained records. Click a peak, step with the arrow keys or drag a time interval. The topology, inspector and rankings share the same selection. Return to live with one click. When both endpoints report a transfer, the server counts it once. A single Agent on a Linux NAS can show its traffic to a PC or a public service and the local process. Connections between two unmonitored devices are invisible.

![Live topology of five simulated hosts with database host details and traffic rankings](docs/workspace.jpg)

**Use a trusted test environment.** Reports contain addresses and process names and use plain HTTP with a shared token. Management pages and read endpoints currently lack authentication. Bind management to loopback and use an isolated network or protected tunnel between hosts.

## Platform and data coverage

Insight targets Linux 5.15+ on x86_64 and ARM64. The [kernel lab](lab/bpf/README.md) covers specific guest kernels in the 5.15, 6.1, 6.6 and 6.12 series. Check BTF, probe attachment permissions and process visibility on each vendor kernel.

On Linux 5.15+ the Agent defaults to `OPENLEPUS_INSIGHT_MODE=auto`. It combines socket snapshots with embedded eBPF lifecycle probes when permitted. With insufficient permissions or missing kernel support, it falls back to snapshots and reports why under Agent status. This can miss short connections. Set `native` to skip eBPF or `hybrid` to require it. Upgrade the Server before deploying new Agents.

Agents use compact uploads by default. Set `OPENLEPUS_INSIGHT_FORMAT=json` to keep sending JSON to a previous Server. The new Server accepts both formats on the same port.

The Server retains five minutes of TCP details, 30 minutes of one-second aggregates and 24 hours of minute trends. Storage pressure can shorten detail retention to 60 seconds. Hatched areas indicate missing observations, not zero traffic. Keep `lib/libduckdb.so` beside the Server. See the [history API](docs/architecture.md#local-history) for verification and storage settings.

## Try it locally

Prepare a Linux build environment using the [development guide](docs/development.md). Run these commands from the repository root.

```bash
moon run build.mbtx -- build
cd dist
export OPENLEPUS_INSIGHT_TOKEN="$(openssl rand -hex 24)"
OPENLEPUS_INSIGHT_DB="$PWD/demo.duckdb" ./openlepus-insight-server 127.0.0.1:19301 127.0.0.1:19302 &
server_pid=$!
./example
```

Open the [local dashboard](http://127.0.0.1:19302/). Five simulated nodes report every second through real HTTP, aggregation and SSE. Select the link between api-gw and svc-01 and open the connection list to see two TCP connections. Stop the example with Ctrl+C, then run `kill "$server_pid"`.

### Follow a peak to a database connection

1. Let the example run for several seconds. Click the peak label in the chart. Step by second with the arrow keys or drag across the chart for interval totals.
2. Select `store-db`, then `orders ↔ postgres`. Check port `5432`. Link TX and RX refer to the left endpoint. Select the database host for its own perspective.
3. Choose **同服务客户端** to see clients of that service or **连接明细** to verify both addresses and ports. Choose **返回实时** to resume the latest window.

![Pinned peak with traffic between orders and postgres and ranked process relationships](docs/peak.jpg)

<details>
<summary>Database host details on a narrow screen</summary>

Selecting a host opens a full-screen inspector. Use the top-left arrow to return to the map.

<img src="docs/mobile.jpg" width="320" alt="Database host traffic, process and peer on a narrow screen">

</details>

## Run on a LAN

Keep `web.wasm`, `bridge.js` and `style.css` alongside the server. Use a browser supporting Wasm-GC and WebAssembly JS string builtins. Run one Agent on each monitored host. Supply the same random `OPENLEPUS_INSIGHT_TOKEN` of at least 16 characters to both programs. Use unique node names and synchronized clocks. Replace 192.168.1.10 with the server address.

```bash
# Server, from dist/
./openlepus-insight-server 192.168.1.10:9301 127.0.0.1:9302

# Run one command per monitored host
./openlepus-insight-agent web-01 http://192.168.1.10:9301 '*'
./openlepus-insight-agent db-01 http://192.168.1.10:9301 '*'
```

The wildcard selects visible TCP connections in the current network namespace. Replace it with a peer IP to filter connections. Listeners are always reported per host. Existing sockets need two samples. Hybrid can also count connections between samples. A connect or accept actor may differ from the current owner.

## Headless Linux NAS

In two terminals under `dist`, set the same random token and run one command in each.

```bash
./openlepus-insight-server 127.0.0.1:9301 127.0.0.1:9302
./openlepus-insight-agent home-nas http://127.0.0.1:9301 '*'
```

From your computer, replace the account and address below and keep the SSH tunnel open.

```bash
ssh -N -L 127.0.0.1:19302:127.0.0.1:9302 user@192.168.1.10
```

Open the [dashboard](http://127.0.0.1:19302/) and transfer a file for several seconds to inspect traffic and NAS processes. Install an Agent inside each Linux VM whose processes you need to see.

With only the NAS Agent, the remote process is unknown. Upload a file to the NAS to observe its RX, then download it to observe its TX.

## Project documentation

- [Architecture and accounting](docs/architecture.md)
- [Development and benchmarks](docs/development.md)
- [TCP lifecycle lab results](lab/bpf/README.md)
