///|
fn lifecycle(e : @wire.Edge) -> String {
  for side in [e.first, e.second] {
    if side is Some(l) && l.closed {
      return if l.reset { " · 重置" } else { " · 已关闭" }
    }
  }
  ""
}

///|
fn agent_status(a : @wire.AgentState) -> Node {
  let label = match a.status {
    "impaired" => "采集受限"
    "late" => "上报超时"
    "delayed" => "延迟"
    "incomplete" => "分片不完整"
    "offline" => "离线"
    "recovered" => "已恢复"
    _ => "在线"
  }
  let good = a.status == "online" || a.status == "recovered"
  let last = if a.last == 0UL { "暂无" } else { stamp(a.last.to_string()) }
  let lines = [
    el("span", [Text(label)], cls=if good { "green" } else { "orange" }),
    Text("  \{a.node}  ·  \{a.address}  ·  最近成功 \{last}"),
  ]
  if a.report is Some(m) {
    let mode = if m.mode == "native" {
      "Native · 可能遗漏短连接"
    } else {
      "Hybrid"
    }
    lines.push(
      el("div", [
        Text(
          "Agent \{m.agent_version} · v\{m.version} · \{mode} · 扫描 \{a.scan_ms} ms · 上报 \{a.bytes} B",
        ),
      ]),
    )
    if a.status != "incomplete" {
      lines.push(
        el("div", [
          Text(
            "活跃 \{m.active} · 关闭 \{m.closed} · 进程未知 \{m.unknown} · 事件丢失 \{m.lost} · Map 失败 \{m.failed} · 预算截断 \{m.omitted} · 缺口 \{m.gaps} · 延迟关闭 \{m.late}",
          ),
        ]),
      )
    }
    if m.reason != "" {
      lines.push(el("div", [Text(m.reason)], cls="orange"))
    }
    lines.push(
      el("small", [
        Text(
          "启动 ID \{m.boot} · 最近核对 \{stamp(m.reconciled.to_string())} · " +
          m.events.join(" / "),
        ),
      ]),
    )
  } else if a.status == "online" || a.status == "recovered" {
    lines.push(
      el("div", [
        Text(
          "v1 · 采集能力未知 · 扫描 \{a.scan_ms} ms · 上报 \{a.bytes} B",
        ),
      ]),
    )
  }
  el("div", lines, cls="item")
}
