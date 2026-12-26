# OpenLepus Insight

[English](README.md)

OpenLepus Insight 是面向小型企业和 Homelab 的独立 TCP 观测工具。它将多台 Linux 主机的连接记录合并为实时拓扑，帮助你回答三个问题。

- 哪些主机正在通信？
- 两端分别是哪个进程、哪个端口？
- 这条链路每秒在两个方向传输了多少数据？

点击节点查看相关进程和监听端口，点击连线查看双向流量，打开连接明细即可固定当前秒并翻页。点击峰值、用方向键逐秒定位或拖选时间区间，拓扑、详情和排行会同步更新。点击「返回实时」即可查看最新窗口。两端同时上报时，每个方向只计一次。只有一端可见时，页面会标记单侧观测。

只在 Linux NAS 上安装 Agent，也可以看到它与电脑或公网服务之间可采集的 TCP 连接及 NAS 侧进程。两台都未安装 Agent 的设备之间的通信不可见。

![五台模拟主机的实时拓扑、数据库主机详情和流量排行](docs/workspace.jpg)

**仅限可信测试环境。** 上报使用明文 HTTP 和共享令牌，页面及读取接口没有登录保护。请将管理端口保留在回环地址，跨机通信使用可信隔离网络或受保护隧道。采集结果含进程名和内网地址。没有安装 Agent 的设备无法提供进程归属。

## 运行环境与数据范围

目标平台为 Linux 5.15+ 的 x86_64 和 ARM64。[内核实验记录](lab/bpf/README.md)覆盖了 5.15、6.1、6.6 和 6.12 系列的特定虚拟机内核。厂商内核的 BTF、探针挂载权限和进程可见性需要在目标设备上核实。

在 Linux 5.15 及以上系统中，Agent 默认使用 `OPENLEPUS_INSIGHT_MODE=auto`，将周期快照与内嵌 eBPF 探针结合。权限不足或内核不支持时自动回退到快照，并在「Agent 采集状态」中说明原因。快照可能遗漏短连接。设为 `native` 可跳过 eBPF，设为 `hybrid` 则要求 eBPF 必须可用。请先升级 Server，再升级 Agent。

Agent 默认使用紧凑二进制格式上报。连接旧版 Server 时，可设置 `OPENLEPUS_INSIGHT_FORMAT=json` 继续使用 JSON。新版 Server 在同一端口兼容两种格式。

Server 保留 5 分钟连接明细、30 分钟秒级聚合和 24 小时分钟趋势。存储压力下连接明细可能缩短到 60 秒。图中斜线表示缺失观测，不能按零流量解读。请保留 Server 旁的 `lib/libduckdb.so`，存储设置和验证方法见[历史查询接口](docs/architecture.md#local-history)。

## 本机体验

按[开发说明](docs/development.md)准备 Linux 构建环境。在仓库根目录执行以下命令。令牌只需在本机示例的两个进程间共享。

```bash
moon run build.mbtx -- build
cd dist
export OPENLEPUS_INSIGHT_TOKEN="$(openssl rand -hex 24)"
OPENLEPUS_INSIGHT_DB="$PWD/demo.duckdb" ./openlepus-insight-server 127.0.0.1:19301 127.0.0.1:19302 &
server_pid=$!
./example
```

打开 [本机页面](http://127.0.0.1:19302/)。示例每秒模拟五个节点，经过真实 HTTP、聚合与 SSE 推送。点击 api-gw 与 svc-01 之间的连线，再打开连接明细可查看两条 TCP 连接。按 Ctrl+C 停止示例，再执行 `kill "$server_pid"` 停止后台服务。

### 从峰值追到数据库连接

1. 等待示例积累几秒数据，点击趋势图上的峰值。左右方向键可以逐秒查看，拖选区间可查看累计字节数。
2. 选择 `store-db`，再选择 `orders ↔ postgres`。检查服务端口 `5432`。链路的 TX 和 RX 以左端主机为准，点击数据库主机则切换为数据库视角。
3. 点击「同服务客户端」查看访问该服务的进程，或打开「连接明细」核对两端地址和端口。点击「返回实时」恢复最新窗口。

![固定峰值后查看 orders 和 postgres 的双向流量及进程关系排行](docs/peak.jpg)

<details>
<summary>窄屏查看数据库主机详情</summary>

选择主机后，详情会占满屏幕。点击左上角箭头可返回拓扑。

<img src="docs/mobile.jpg" width="320" alt="窄屏下的数据库主机双向流量、进程与对端">

</details>

## 在局域网中使用

Server 需要同目录的 `web.wasm`、`bridge.js` 和 `style.css`。请使用支持 Wasm-GC 和 WebAssembly JS 字符串内建函数的浏览器。每台被观测的主机只需一个 Agent。两侧通过环境变量 `OPENLEPUS_INSIGHT_TOKEN` 提供同一个随机令牌，至少 16 个字符。确保节点名不同、系统时钟同步。下例假设 Server 的局域网地址为 192.168.1.10。

```bash
# Server，在 dist 目录启动
./openlepus-insight-server 192.168.1.10:9301 127.0.0.1:9302

# 第一台和第二台主机分别运行一条命令
./openlepus-insight-agent web-01 http://192.168.1.10:9301 '*'
./openlepus-insight-agent db-01 http://192.168.1.10:9301 '*'
```

星号选择当前网络命名空间中可见的 TCP 连接，也可改为一个对端 IP。监听端口始终按主机上报。已有连接需要两次采样，Hybrid 还能统计采样之间完成的连接。发起或接受连接的进程可能与当前持有者不同。

## 在无显示器的 Linux NAS 上体验

在 NAS 的两个终端进入 `dist`，按本机体验的方式设置同一个随机令牌，分别运行以下命令。

```bash
./openlepus-insight-server 127.0.0.1:9301 127.0.0.1:9302
./openlepus-insight-agent home-nas http://127.0.0.1:9301 '*'
```

在自己的电脑上用实际 SSH 账号和 NAS 地址替换示例值，保持隧道开启。

```bash
ssh -N -L 127.0.0.1:19302:127.0.0.1:9302 user@192.168.1.10
```

打开[本机页面](http://127.0.0.1:19302/)，向 NAS 传输一个持续数秒的大文件，查看 NAS 侧进程与流量。要查看 Linux 虚拟机内部的进程，请在对应虚拟机内安装 Agent。

只在 NAS 上运行 Agent 时，对端进程显示为未知。要比较发送和接收方向，可分别向 NAS 上传文件和从 NAS 下载文件，观察 NAS 的 RX 和 TX。

## 项目文档

- [设计、接口与统计边界](docs/architecture.md)
- [构建、测试与性能基线](docs/development.md)
- [TCP 连接生命周期实验结果](lab/bpf/README.md)
