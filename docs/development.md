# 构建与验证

目标环境为 Linux。开发使用 MoonBit Native 与 JS 后端、C 编译器、Linux UAPI 头文件和 GNU Make。测试工具链为 moon 0.1.20261207，moon.mod 固定 moonbitlang/async 0.22.11。首次构建需要能获取依赖。无需加载 eBPF 程序。

```bash
make test
make build
```

make test 执行 Native 与 JS 检查和单元测试。make build 将两个服务程序、页面、压测工具 bench 和示例 example 放到 dist/。静态入口源文件为 web/index.html。修改页面后重新构建并重启 Server。dist/、_build/ 和依赖缓存不进入版本控制。

## 验证清单

1. 自动化用例覆盖进程身份、双栈地址、单端和双端计数、去重截止时间、冲突、回环、方向反转、110 条并发明细、布局与标签转义。本版通过 9 项 Native 和 2 项 JS 测试。
2. 按 [README](../README.md) 启动五节点示例。点击网关，确认 nginx 和 443 监听。选择到 svc-01 的链路，核对两条连接、8080 端口及双向变化。窄屏选择 store-db，核对 postgres 与 5432。可参考[节点](node.png)和[窄屏](mobile.png)截图。
3. 真实双节点实验要求非特权用户命名空间、网络命名空间、veth、unshare、/usr/bin/ip、curl。执行下列命令，最后的 jq 校验应返回 true。测试程序只在临时网络栈配置地址。

```bash
make lab > /tmp/insight-lab-output.txt
sed -n 's/^data: //p' /tmp/insight-lab-output.txt | jq -se '
  [.[] | select(.unique != "0")] |
  length == 12 and all(
    (.hosts | length) == 2 and (.links | length) == 1 and
    .raw == "2621440" and .unique == "1310720" and
    .links[0].ab == "1048576" and .links[0].ba == "262144" and
    (.hosts[1].ports[0] | contains("18080")) and
    (.links[0].flows[0].a | contains("mesh-client")) and
    (.links[0].flows[0].b | contains("mesh-server"))
  )'
```

两个 Agent、一个 Server 和 SSE 客户端分别运行，两个业务进程通过 veth 真实传输。12 轮共 15 MiB，端点原始值 30 MiB，去重值 15 MiB。本版通过上述校验。该实验共享同一宿主机的内核与 /proc。

## 负载基线

在 dist 目录按 README 启动本机 Server，使用相同令牌在另一终端执行 ./bench。使用 127.0.0.1 的 19301 和 19302 端口，测试期间不要同时运行 example 或其他 Agent。压测工具生成模拟端点，并发提交给真实 Server，核对实际 SSE 窗口、节点数、连接数和字节计数。

本次 Linux x86_64 本机回环实测见[样本](benchmark.csv)。每档 14 轮，迭代 0 和 1 为预热，后 12 轮统计。各阶段单位为毫秒。

| 模拟节点 | 端点/秒 | TCP 配对 | 整批 POST 中位 / 最大 | SSE 中位 / 最大 |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 20 | 10 | 0.5 / 1 | 674.5 / 682 |
| 10 | 2,000 | 1,000 | 8 / 20 | 678.5 / 699 |
| 40 | 20,000 | 10,000 | 69.5 / 77 | 712 / 746 |

POST 时间不含模拟数据生成。SSE 从窗口结束计到客户端解析完成，包括 650 ms 结算等待。最大档是 20 对节点间的 10,000 条 TCP 连接。结果未覆盖真实跨机延迟、浏览器绘制上万条独立链路、多订阅者或长时间稳定性。原始运行日志可能包含敏感主机信息，提交前只保留脱敏的汇总指标。
