# 设计与统计边界

OpenLepus Insight 由独立的 Agent、Server 和浏览器页面组成。普通 Linux 主机即可部署。没有外部数据库，服务重启会丢失窗口状态。

```mermaid
flowchart LR
  A[Agent A] -->|POST /report| S[Server]
  B[Agent B] -->|POST /report| S
  S --> W[按秒汇合与去重]
  W --> T[拓扑与进程详情]
  T -->|GET /events| U[Web UI]
  T -->|GET /snapshot| Q[单次快照]
```

## 采集

- agent/linux.c 提供 Inet Diag 查询、TCP_INFO 解析与 /proc 遍历。agent/collector.mbt 用 socket inode 关联文件描述符，读取 PID、进程启动时间和名称。相邻快照确认同一个 Cookie 和 inode，再计算单调计数差值。单机 Cookie 不用于跨主机匹配。
- 每个整秒开始采样。窗口编号是结束时的 Unix 秒。只有相邻两秒均采集成功才上报差值。TX 取已确认发送字节，RX 取接收字节。低权限可能隐藏持有者，多持有者或归属变化时不强制分给某一进程。
- 采集不读取报文正文。接口只覆盖可见的 TCP LISTEN 和 ESTABLISHED。当前方案会漏掉窗口之间消失的短连接，不能统计网络协议头开销。关联依赖地址可对应和时钟同步。

## 接口与窗口

| 接口 | 约定 |
| --- | --- |
| 上报端口 POST /report | JSON Batch，Authorization 使用 Bearer 共享令牌。成功或相同批次重放返回 200，格式错误 400，未授权 401，冲突或过期 409，超过节点上限 429 |
| 管理端口 GET / | Web UI，静态脚本为 /web.js |
| GET /snapshot | 最新完整 Frame，尚未生成时返回 null |
| GET /events | SSE，id 为窗口编号，data 为完整 Frame。重连只获取最新结果 |

数据定义见 [wire/types.mbt](../wire/types.mbt)。64 位无符号值在 JSON 中为十进制字符串。节点名应唯一。每个节点每秒一批，同一窗口的不同内容不能相互覆盖。上报超时 230 ms，网络错误等待 30 ms 后再试一次。当前单批上限为 4 MiB 和 20,000 条端点，每窗最多 128 个节点。这些是接收限制，不能据此推算并发容量。

Server 在窗口结束 650 ms 后结算一次。没有上报的节点从当前视图消失，不据此断言物理设备离线。没有持久化队列，迟到和中断可能导致窗口缺失。慢客户端可能跳帧。

## 关联与去重

同一窗口按一对地址和端口归组，回环流量按节点隔离。双端 TX 各计一次，用对端 RX 做交叉校验。单侧记录采用本地 TX + RX。重复方向出现多个候选时标为冲突，不进入去重总量。跨窗口 ACK 及单侧、双侧切换可能造成偏差。

| 指标 | 含义 |
| --- | --- |
| raw / unique | 端点收发合计 / 去重后的 TCP 字节 |
| pairs / singles | 两端配对和单侧连接数量 |
| skew / conflicts | 收发不一致和无法唯一配对的分组数 |
| hosts | 每个上报节点的 TCP 相关进程及监听列表 |
| links | 每个节点对的双向流量和全部连接明细，单侧远端按 IP 表示 |
| edges | 去重后流量前 100 的连接列表 |

server/topology.mbt 在截取排行榜前汇总链路。按节点名规范化左右顺序时同时翻转端点和计数，A、B 不表示发起方与服务方。web/layout.mbt 按连通分量和广度优先层级布局。web/topology.mbt 根据节点、链路身份保留选择，流量变化不改变层级。线宽分档且有上限，准确值见数字。较密集的图可用选择框定位。
