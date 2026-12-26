///|
let titles : Array[String] = [
  "主机", "进程", "主机关系", "进程关系", "连接明细", "Agent", "冲突观测",
]

///|
fn active_label(v : Item) -> String {
  if (old() && external(v.a) && v.kind == 0) ||
    (!old() && !(series().get(s.to) is Some({ observed: 1, .. }))) {
    return "—"
  }
  v.active.to_string()
}

///|
fn info(v : Item) -> String {
  let service = if v.port > 0 {
    " · " + v.svc + " " + v.ip + ":" + v.port.to_string()
  } else {
    ""
  }
  let origin = match v.kind {
    0 => ""
    1 => v.a + " · "
    3 => v.a + " ↔ " + v.b + " · "
    _ => ""
  }
  origin + quality(v.flags) + service
}

///|
fn agent_match(host : String) -> Bool {
  s.agent_filter == "" || s.active.health.get(host) == Some(s.agent_filter)
}

///|
fn fits(v : Item) -> Bool {
  if !agent_match(v.a) && !agent_match(v.b) {
    return false
  }
  if v.tx + v.rx < s.min.to_uint64() ||
    !match_text(
      v.name +
      " " +
      info(v) +
      " " +
      v.p +
      " " +
      v.q +
      " " +
      badge(v.a) +
      " " +
      s.active.listening.get(v.p).unwrap_or([]).join(" "),
    ) {
    return false
  }
  match s.mask {
    "paired" => (v.flags & 1) == 0
    "single" => (v.flags & 1) != 0
    "unknown" => (v.flags & 4) != 0
    "skew" => (v.flags & 2) != 0
    "closed" => v.closed > 0
    _ => true
  }
}

///|
fn ordered(items : Array[Item]) -> Unit {
  fn value(v : Item) -> UInt64 {
    match s.sort {
      1 => v.tx
      2 => v.rx
      3 => v.active.to_uint64()
      _ => v.tx + v.rx
    }
  }
  items.sort_by((a, b) => {
    let delta = value(a).compare(value(b))
    if delta == 0 {
      a.id.compare(b.id)
    } else if s.asc {
      delta
    } else {
      -delta
    }
  })
}

///|
fn inspect_panel() -> String {
  if !s.show || s.selected == "" {
    return ""
  }
  let top = "<div class=bar>" +
    tool("close", 0, "left", "返回拓扑") +
    "<strong>观测详情</strong><div class=gap></div>" +
    tool("close", 0, "x", "关闭") +
    "</div>"
  guard selected() is Some(v) else {
    return top +
      "<div class=empty>" +
      (if s.loading {
        "读取中…"
      } else {
        "所选对象在此窗口无记录"
      }) +
      "</div>"
  }
  let name = esc(v.name)
  let sub = if v.kind == 0 { badge(v.a) + " · " } else { "" }
  let dir = if v.kind >= 2 { esc(v.a) + " " } else { "" }
  let mut actions = ""
  if v.kind == 0 && !old() && !external(v.a) {
    actions += btn(
      "expand",
      0,
      if opened(v.a) {
        "收起进程"
      } else {
        "展开进程"
      },
    )
  }
  if v.kind == 1 {
    actions += btn("focus", 0, "直接对端")
  }
  if !short() {
    actions += btn("detail", 0, "连接明细 →")
  } else {
    actions += "<small>明细已过期</small>"
  }
  let mut rows = ""
  fn add(e : Item) -> String {
    let n = esc(e.name)
    "<button class=row \{action("pick",register(e.id))}><div><b>\{n}</b><br><small>\{esc(info(e))}</small></div><div class=gap></div>\{rate(e.tx+e.rx)}\{icon("right")}</button>"
  }
  if v.kind == 1 {
    rows += "<details><summary>进程实例</summary>" + esc(v.p) + "</details>"
  }
  if v.kind > 0 {
    for id in ["h" + v.a, "h" + v.b, "p" + v.p, "p" + v.q] {
      if s.active.lookup(id) is Some(e) && e.id != v.id {
        rows += add(e)
      }
    }
  }
  if v.kind == 1 {
    for port in s.active.listening.get(v.p).unwrap_or([]) {
      rows += "<div class=item>监听 " + esc(port) + "</div>"
    }
  }
  if v.kind == 3 && v.port > 0 {
    actions += btn("scope", 3, "同服务客户端")
  }
  if v.kind < 3 {
    let group = if old() { 2 } else { 3 }
    let peers = s.active.groups[group]
      .values()
      .filter(e => e.id != v.id && related(v, e) && fits(e))
      .to_array()
    ordered(peers)
    rows += "<div class=between>匹配关系 " +
      peers.length().to_string() +
      "</div>"
    if v.kind == 0 {
      let ps = s.active.groups[1]
        .values()
        .filter(e => e.a == v.a && fits(e))
        .to_array()
      ordered(ps)
      for i in 0..<ps.length().min(5) {
        rows += add(ps[i])
      }
      if ps.length() > 5 {
        rows += btn("scope", 1, "查看主机进程")
      }
    }
    for i in 0..<peers.length().min(6) {
      rows += add(peers[i])
    }
    if peers.length() > 6 {
      rows += btn("scope", group, "全部关系 →")
    }
  }
  let status = if old() {
    "分钟汇总"
  } else {
    "末秒活跃 \{active_label(v)} · 新建 \{v.opened} · 关闭 \{v.closed}"
  }
  top +
  (
    $|<div class=inside><div class=identity><div class=avatar>\{icon(["server","layers","link","link"][v.kind])}</div><div><h3>\{name}</h3><small>\{sub}\{esc(info(v))}</small></div></div>
    $|<div class=two><div><small>↗ \{dir}发送 TX</small><h3>\{rate(v.tx)}</h3></div><div><small>↙ \{dir}接收 RX</small><h3>\{rate(v.rx)}</h3></div></div>
    $|<div class=between><b>双向趋势</b><small>\{clock(s.to)}</small><div class=gap></div>\{tool("mirror",0,"chart","镜像或同轴")}</div>\{spark()}
    $|<div class=between>\{status}</div><div class=buttons>\{actions}</div>\{rows}<div id=extras></div></div>
  )
}

///|
fn endpoint(r : Record, k : String) -> String {
  str(r, "host_" + k) + " " + str(r, "ip_" + k) + ":" + str(r, "port_" + k)
}

///|
fn state_text(r : Record) -> String {
  if num(r, "rst") > 0 {
    "RST"
  } else if num(r, "closed") > 0 {
    "关闭"
  } else {
    "活跃"
  }
}

///|
fn popup() -> String {
  if s.flow < 0 || s.flow >= s.flows.length() {
    return ""
  }
  let r = s.flows[s.flow]
  let mut html = "<div class=bar><strong>TCP · " +
    clock(num(r, "ts")) +
    "</strong><div class=gap></div>" +
    tool("dismiss", 0, "x", "关闭") +
    "</div>"
  for k in ["a", "b"] {
    let p = str(r, "proc_" + k)
    html += "<h4>" +
      esc(endpoint(r, k)) +
      "</h4>" +
      esc(who(p).1) +
      "<small> " +
      esc(p) +
      "</small><p>发送 " +
      fmt(bytes(r, if k == "a" { "ab" } else { "ba" })) +
      "</p>"
  }
  html +
  state_text(r) +
  " · " +
  quality(num(r, "quality")) +
  (if num(r, "service_port") > 0 {
    " · 服务 " + esc(str(r, "service_ip") + ":" + str(r, "service_port"))
  } else {
    ""
  })
}

///|
fn ranks() -> String {
  let small = s.panel < 0
  let k = if small { s.rank } else { s.panel }
  let mut header = ""
  if small {
    for i in 0..<5 {
      header += btn("tab", i, titles[i], on=k == i)
    }
    header = "<div class='bar ranks'><strong>流量排行</strong><div class=tabs>" +
      header +
      "</div><div class=gap></div>" +
      tool("fold", 0, if s.folded { "down" } else { "up" }, "折叠或展开") +
      "</div>"
    if s.folded {
      return header
    }
  } else {
    header = "<div class='bar drill'>" +
      btn("overview", 0, "← 返回拓扑") +
      "<strong>" +
      titles[k] +
      "</strong><div class=gap></div><small>" +
      label() +
      "</small></div>"
  }
  if s.filter != "" {
    let label = if s.active.lookup(s.filter) is Some(t) {
      if k == 3 && t.kind == 3 {
        t.svc + " " + t.ip + ":" + t.port.to_string()
      } else {
        t.name
      }
    } else {
      "对象无记录"
    }
    header += btn("clear", 0, esc(label) + " ×")
  }
  if k == 5 {
    let mut rows = ""
    for h, status in s.active.health {
      if s.live || !agent_match(h) || !match_text(h) {
        continue
      }
      rows += "<div class=item>" + esc(h) + " · " + esc(status) + "</div>"
    }
    return header +
      "<div class=inside>" +
      (if s.live {
        "当前诊断"
      } else if old() {
        "分钟趋势无 Agent 诊断"
      } else {
        "所选时段最后上报状态"
      }) +
      rows +
      "<div id=agents></div></div>"
  }
  if k == 6 {
    if short() || s.flow_error != "" {
      return header +
        "<div class=empty>" +
        (if short() { "冲突记录已过期" } else { s.flow_error }) +
        "</div>"
    }
    let mut html = ""
    for i in 0..<s.flows.length().min(20) {
      let r = s.flows[i]
      let evidence = esc(
        r.get("observation").map(x => x.stringify()).unwrap_or(""),
      )
      html += "<div class=item>" +
        clock(num(r, "ts")) +
        " · " +
        esc(str(r, "node")) +
        "<br>" +
        evidence +
        "</div>"
    }
    return header +
      "<div class=inside>以下原始观测未计入去重流量" +
      html +
      "</div><div class=pager>" +
      (if s.page > 0 { btn("page", -1, "上一页") } else { "" }) +
      " 第 \{s.page+1} 页 " +
      (if s.flows.length() > 20 { btn("page", 1, "下一页") } else { "" }) +
      "</div>"
  }
  if old() && k >= 3 {
    return header +
      "<div class=empty>分钟趋势不保留进程关系及连接明细</div>"
  }
  if k == 4 && (short() || s.flow_error != "") {
    return header +
      "<div class=empty>" +
      (if short() { "该时段连接明细已过期" } else { s.flow_error }) +
      btn("live", 0, "返回实时") +
      "</div>"
  }
  let size = if small { 5 } else { 20 }
  let start = s.page * size
  let mut rows = ""
  fn row(
    i : Int32,
    name : String,
    desc : String,
    tx : UInt64,
    rx : UInt64,
    count : String,
    attr : String,
  ) -> String {
    let total = tx + rx
    fn unit(n : UInt64) -> String {
      if k == 4 {
        fmt(n)
      } else {
        rate(n)
      }
    }
    let value = unit(total)
    (
      $|<button class=tr \{attr}><span>\{start+i+1}</span><div><b>\{esc(name)}</b><small>\{esc(desc)}</small></div><span>\{unit(tx)}</span><span>\{unit(rx)}</span><div class=sum><strong>\{value}</strong></div><span>\{count}</span>\{icon("right")}</button>
    )
  }
  let mut more = false
  if k == 4 {
    more = s.flows.length() > size
    for i in 0..<size.min(s.flows.length()) {
      let r = s.flows[i]
      let name = endpoint(r, "a") + " ↔ " + endpoint(r, "b")
      let desc = clock(num(r, "ts")) +
        " · " +
        who(str(r, "proc_a")).1 +
        " ↔ " +
        who(str(r, "proc_b")).1 +
        " · " +
        quality(num(r, "quality"))
      rows += row(
        i,
        name,
        desc,
        bytes(r, "ab"),
        bytes(r, "ba"),
        state_text(r),
        action("flow", i),
      )
    }
  } else {
    let scope = s.active.lookup(s.filter)
    let items = s.active.groups[k]
      .values()
      .filter(v => {
        fits(v) &&
        (
          s.filter == "" ||
          (
            scope is Some(t) &&
            (if t.kind == 3 && k == 3 {
              t.svc == v.svc && t.ip == v.ip && t.port == v.port
            } else {
              related(t, v)
            })
          )
        )
      })
      .to_array()
    ordered(items)
    more = items.length() > start + size
    for j in start..<(start + size).min(items.length()) {
      let v = items[j]
      rows += row(
        j - start,
        v.name,
        info(v),
        v.tx,
        v.rx,
        active_label(v),
        action("pick", register(v.id)),
      )
    }
  }
  let mut head = ""
  for idx in [1, 2, 0, 3] {
    let name = [
        "合计",
        "TX",
        "RX",
        if k == 4 {
          "状态"
        } else if old() {
          "峰值活跃"
        } else {
          "末秒活跃"
        },
      ][idx]
    head += btn(
      "sort",
      idx,
      name + (if s.sort != idx { "" } else if s.asc { " ↑" } else { " ↓" }),
    )
  }
  let mut pager = ""
  if small {
    pager = btn("more", k, "展开列表 →")
  } else {
    if s.page > 0 {
      pager += btn("page", -1, "上一页")
    }
    pager += " 第 \{s.page+1} 页 "
    if more {
      pager += btn("page", 1, "下一页")
    }
  }
  if rows == "" {
    rows = "<div class=empty>没有匹配的记录</div>"
  }
  header +
  "<div class='tr th'><span>#</span><span>对象 · 左端收发</span>" +
  head +
  "<span></span></div>" +
  rows +
  "<div class=pager>" +
  pager +
  "</div>"
}

///|
fn overview() -> Unit {
  let mut unique = 0UL
  let mut raw = 0UL
  let mut observed = 0
  let mut flags = 0
  let mut conflicts = 0
  for t = s.from; t <= s.to; t = t + bucket() {
    if series().get(t) is Some(v) {
      unique += v.tx + v.rx
      raw += v.raw
      observed += v.observed
      flags = flags | v.flags
      conflicts += v.conflicts
    }
  }
  let ok = observed > 0 && (!s.live || s.connected)
  let active = series().get(s.to).map(p => p.active).unwrap_or(-1)
  let known = ok && !s.loading && s.error == "" && !s.truncated
  let mut html = ""
  for
    i, (glyph, title, val) in [
      ("transfer", "去重流量", if ok { rate(unique) } else { "—" }),
      ("wave", "原始观测", if ok && !old() { rate(raw) } else { "—" }),
      (
        "link",
        "末秒活跃连接",
        if known &&
          !old() &&
          active >= 0 &&
          series().get(s.to) is Some({ observed: 1, .. }) {
          active.to_string()
        } else {
          "—"
        },
      ),
      (
        "layers",
        "进程实例",
        if known {
          s.active.groups[1].length().to_string()
        } else {
          "—"
        },
      ),
      (
        "server",
        "Agent",
        if old() || s.loading || (s.live && !s.connected) {
          "—"
        } else {
          s.active.health.length().to_string()
        },
      ),
    ] {
    let contents = "<div class=glyph>\{icon(glyph)}</div><div><small>\{title}</small><h2>\{val}</h2></div>"
    if i < 2 {
      html += "<div class=metric>" + contents + "</div>"
    } else {
      html += "<button class=metric \{action("metric",[4,1,5][i-2])}>" +
        contents +
        icon("right") +
        "</button>"
    }
  }
  paint("metrics", html)
  let notes = []
  if !s.connected {
    notes.push("实时连接中断 · 自动重连中")
  }
  if !s.available {
    notes.push("历史存储不可用")
  }
  if s.pressure || shortened() {
    notes.push("存储压力 · 明细仅保留 60 秒")
  }
  if s.dropped != "" && s.dropped != "0" {
    notes.push("丢弃 " + esc(s.dropped))
  }
  if s.error != "" {
    notes.push(s.error)
  }
  if s.truncated {
    notes.push("已达查询上限 · 部分数据")
  }
  if observed == 0 {
    notes.push("无观测")
  } else if (flags & 8) != 0 {
    notes.push("覆盖不全")
  }
  if conflicts > 0 {
    notes.push(
      if short() {
        "冲突 \{conflicts} · 已排除"
      } else {
        btn("metric", 6, "冲突 \{conflicts} · 查看排除记录 →")
      },
    )
  }
  let coverage = "覆盖 \{observed}/\{s.to-first()+1} 秒 · 已提交 \{clock(s.committed)}"
  paint("notice", if notes.is_empty() { "" } else { notes.join(" · ") })
  paint("coverage", coverage)
}
