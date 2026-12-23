# OpenLepus Insight

[简体中文](README_zh_CN.md)

OpenLepus Insight is a standalone TCP monitor for small businesses and homelabs. It combines reports from Linux hosts into a live map. Use it to find out which hosts are talking, which processes and ports are involved, and how much data moves in each direction every second.

Select a host to see processes and listeners. Select a link to inspect both directions and every connection. When both endpoints report a transfer, the server counts it once. A single Agent on a Linux NAS can show its traffic to a PC or a public service and the local process. Connections between two unmonitored devices are invisible.

![Five simulated nodes with two connections on the selected gateway link](docs/topology.png)

The current Agent samples sockets periodically and can miss short connections. The [next release](docs/requirements.md) targets Linux 5.15+ on x86_64 and ARM64, enhanced short-flow coverage, process topology, 30 minutes of aggregates, five minutes of connection details and management login.

## Try it locally

Prepare a Linux build environment using the [development guide](docs/development.md). Run these commands from the repository root.

```bash
make build
cd dist
export OPENLEPUS_INSIGHT_TOKEN="$(openssl rand -hex 24)"
./openlepus-insight-server 127.0.0.1:19301 127.0.0.1:19302 &
server_pid=$!
./example
```

Open the [local dashboard](http://127.0.0.1:19302/). Five simulated nodes report every second through real HTTP, aggregation and SSE. Select the link between api-gw and svc-01 to see two TCP connections. Stop the example with Ctrl+C, then run `kill "$server_pid"`.

## Run on a LAN

Keep `index.html` and `web.js` alongside the server. Run one Agent on each monitored host. Supply the same random `OPENLEPUS_INSIGHT_TOKEN` of at least 16 characters to both programs. Use unique node names and synchronized clocks. Replace 192.168.1.10 with the server address.

```bash
# Server, from dist/
./openlepus-insight-server 192.168.1.10:9301 127.0.0.1:9302

# Run one command per monitored host
./openlepus-insight-agent web-01 http://192.168.1.10:9301 '*'
./openlepus-insight-agent db-01 http://192.168.1.10:9301 '*'
```

The wildcard selects visible TCP connections in the current network namespace. Replace it with a peer IP to filter connections. Listeners are always reported per host. Rates require two snapshots.

**Use a trusted test environment.** Reports contain addresses and process names and use plain HTTP with a shared token. Management pages and read endpoints currently lack authentication. Bind management to loopback and use an isolated network or protected tunnel between hosts.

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

## Project documentation

- [Requirements and acceptance](docs/requirements.md)
- [Architecture and accounting](docs/architecture.md)
- [Development and benchmarks](docs/development.md)
- [Milestone evidence and handoff](docs/handoff.md)
