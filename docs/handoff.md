# 开发交接

## 从这里继续

先读[需求与验收条件](requirements.md)，再看[统计边界](architecture.md)和[验证记录](development.md)。仓库本身包含当前产品代码、测试、模拟器与文档，无需其他项目或先前会话。

- 产品名称为 OpenLepus Insight，仓库为 openlepus/openlepus-insight。它与 OpenLepus OS 独立部署、独立发布。对外介绍聚焦用户场景和网络能力，语言与工具链只出现在开发资料和必要的构建文件中。
- 服务程序为 openlepus-insight-server、openlepus-insight-agent。启动前设置 OPENLEPUS_INSIGHT_TOKEN。部署时保持报告协议兼容，Server 与页面资产一起更新。
- 以当前代码和需求文档的首版验收表为基线。候选方向尚未排期。当前不做容器编排环境、自动封禁或硬件依赖。
- 已有真实 Linux TCP 实验，但两端仍共享宿主机内核和 /proc。模拟五节点页面及四十节点负载均不能替代跨物理主机验证。
- 新仓库尚未确定对外发布许可证。licenses/ 保留依赖的许可文本。

## 建议优先讨论的下一步

完整快照易于重连和核对，但每个浏览器每秒都收到所有连接明细。先在现有基准上记录每窗字节数、并发订阅开销和窗口到达延迟，再决定是否拆分摘要和按需明细。避免用排行榜替代完整拓扑。选中节点或链路后，应能核对明细的窗口与摘要一致，切换选择和重连不能串数据。

另一个独立方向是降低 Agent 每秒遍历 /proc 的成本。缓存需要复核进程启动时间、持有者变化和 Socket 生命周期。优化前后都要跑真实双节点测试，避免用丢失归属换取低耗时。

## 入口

| 工作 | 文件 |
| --- | --- |
| 采集调度和快照 | agent/main.mbt、agent/collector.mbt、agent/linux.c |
| 接收、窗口和连接去重 | server/main.mbt、server/merge.mbt |
| 拓扑汇总和数据模型 | server/topology.mbt、wire/types.mbt |
| 页面和交互 | web/index.html、web/main.mbt、web/layout.mbt、web/topology.mbt |
| 示例与负载 | example/main.mbt、bench/main.mbt、lab/verify.c |
| 本地验证 | make test、make build、make lab |
