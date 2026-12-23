///|
struct View {
  mut current : @wire.Frame?
  mut selected : String
  mut keys : Array[String]
  mut page : Int32
}

///|
fn select_item(index : Int32, reset : Bool) -> Unit = "dom" "select"

///|
fn heading(label : String, title : String) -> Array[Node] {
  [el("small", [Text(label)]), el("h3", [Text(title)])]
}

///|
fn message(label : String, title : String, note : String) -> Array[Node] {
  [..heading(label, title), el("p", [Text(note)])]
}

///|
fn describe(h : @wire.Host) -> Array[Node] {
  let lines = heading("节点详情", h.id)
  for
    group in [
      ("TCP 进程", h.processes, "未识别到进程"),
      ("监听端口", h.ports, "无监听端口"),
    ] {
    lines.push(el("h4", [Text("\{group.0}　\{group.1.length()}")]))
    for p in group.1 {
      lines.push(el("div", [Text(p)], cls="item"))
    }
    if group.1.is_empty() {
      lines.push(Text(group.2))
    }
  }
  lines
}

///|
fn describe_link(l : @wire.Link, v : View) -> Array[Node] {
  let count = l.flows.length()
  v.page = v.page.min((count - 1) / 20).max(0)
  let lines = heading(
    "链路详情 · \{count} 条 TCP 连接",
    "\{l.left} ↔ \{l.right}",
  )
  for pair in [("A → B ", l.ab), ("B → A ", l.ba)] {
    lines.push(
      el(
        "div",
        [Text(pair.0), el("strong", [Text(size(pair.1) + "/s")])],
        cls="rate",
      ),
    )
  }
  if count > 20 {
    lines.push(
      el(
        "div",
        [
          el("button", [Text("上一页")], attrs=[("data-step", "-1")]),
          Text("\{v.page+1} / \{(count+19)/20}"),
          el("button", [Text("下一页")], attrs=[("data-step", "-2")]),
        ],
        cls="pages",
      ),
    )
  }
  for i = v.page * 20; i < ((v.page + 1) * 20).min(count); i = i + 1 {
    let e = l.flows[i]
    let note = match e.status {
      "skew" => " · 计数差异"
      "single" => " · 对端进程未知"
      _ => ""
    }
    lines.push(
      el(
        "div",
        [
          el("small", [Text("TCP \{i+1}\{note}\{lifecycle(e)}")]),
          el("div", [Text("A　" + e.a)]),
          el("div", [Text("B　" + e.b)]),
          el("em", [Text("→ \{size(e.ab)}/s　← \{size(e.ba)}/s")]),
        ],
        cls="flow",
      ),
    )
  }
  lines
}

///|
fn choice(index : Int32, label : String) -> Node {
  el("option", [Text(label)], attrs=[("value", index.to_string())])
}

///|
fn button(
  index : Int32,
  active : Bool,
  label : String,
) -> Array[(String, String)] {
  [
    ("role", "button"),
    ("tabindex", "0"),
    ("data-index", index.to_string()),
    ("aria-label", label),
    ("aria-pressed", active.to_string()),
  ]
}

///|
fn render_map(v : View, f : @wire.Frame, reset : Bool) -> Unit {
  let graph = layout(f)
  let keys = graph.ids.map(key)
  for l in f.links {
    keys.push(link_key(l))
  }
  let options_changed = keys != v.keys || v.keys.is_empty()
  v.keys = keys
  let labels = [choice(-3, "选择节点或链路")]
  let mut selected = -3
  let mut info = if v.selected == "" {
    message(
      "实时拓扑",
      "\{f.hosts.length()} 个节点 · \{f.links.length()} 条链路",
      "点击节点查看进程和监听端口。点击连线查看通信双方及每条连接的收发流量。",
    )
  } else {
    message(
      "当前窗口", "暂无此项数据", "节点或链路未上报，恢复后将自动更新。",
    )
  }
  let shapes = []
  let counters : Map[Vertex, Int32] = Map([])
  let totals : Map[Vertex, UInt64] = Map([])
  let hosts : Map[String, @wire.Host] = Map([])
  for h in f.hosts {
    hosts[h.id] = h
  }
  for i, l in f.links {
    let (a, b) = ends(l)
    let n = graph.ids.length() + i
    let title = l.left + " ↔ " + l.right
    labels.push(choice(n, "↔ " + title))
    let active = v.selected == keys[n]
    if active {
      selected = n
      info = describe_link(l, v)
    }
    let (d, x, y) = path(graph.points[a], graph.points[b])
    let volume = l.ab + l.ba
    for id in (if a == b { [a] } else { [a, b] }) {
      counters[id] = counters.get(id).unwrap_or(0) + 1
      totals[id] = totals.get(id).unwrap_or(0UL) + volume
    }
    let style = if active {
      "selected"
    } else if l.external {
      "single"
    } else if volume == 0UL {
      "idle"
    } else {
      ""
    }
    let text = size(volume) + "/s"
    shapes.push(
      el(
        "g",
        [
          el("title", [Text("\{title} · \{l.flows.length()} TCP")]),
          el("path", [], cls="hit", attrs=[("d", d)]),
          el("path", [], cls="wire", attrs=[
            ("d", d),
            ("stroke-width", weight(volume).to_string()),
          ]),
          el("rect", [], attrs=[
            ("x", "\{x-53}"),
            ("y", "\{y-13}"),
            ("width", "106"),
            ("height", "26"),
            ("rx", "13"),
          ]),
          el("text", [Text(text)], attrs=[("x", "\{x}"), ("y", "\{y+4}")]),
        ],
        cls="link " + style,
        attrs=button(n, active, title + " " + text),
      ),
    )
  }
  for i, id in graph.ids {
    let pos = graph.points[id]
    let name = id.1
    let active = v.selected == keys[i]
    let kind = if id.0 { "未上报" } else { "节点" }
    labels.push(choice(i, kind + " · " + name))
    if active {
      selected = i
      info = if id.0 {
        message(
          "单侧观测", name, "仅识别到对端地址，无法确定其进程或监听端口。",
        )
      } else {
        describe(hosts[id.1])
      }
    }
    let style = if active { "selected" } else if id.0 { "single" } else { "" }
    let caption = if id.0 {
      "单侧观测"
    } else {
      "\{counters.get(id).unwrap_or(0)} 链路"
    }
    let traffic = size(totals.get(id).unwrap_or(0UL))
    shapes.push(
      el(
        "g",
        [
          el("title", [Text(name)]),
          el("rect", [], attrs=[
            ("width", "154"),
            ("height", "58"),
            ("rx", "12"),
          ]),
          el("circle", [], attrs=[("cx", "16"), ("cy", "18"), ("r", "4")]),
          el(
            "svg",
            [el("text", [Text(name)], attrs=[("x", "0"), ("y", "19")])],
            attrs=[("x", "27"), ("y", "4"), ("width", "120"), ("height", "26")],
          ),
          el("text", [Text("\{caption} · \{traffic}/s")], cls="caption", attrs=[
            ("x", "12"),
            ("y", "44"),
          ]),
        ],
        cls="host " + style,
        attrs=[
          ..button(i, active, kind + " " + name),
          ("transform", "translate(\{pos.x-77},\{pos.y-29})"),
        ],
      ),
    )
  }
  let svg = if keys.is_empty() {
    el("p", [Text("等待 Agent 上报 TCP 数据…")], cls="empty")
  } else {
    el("svg", shapes, attrs=[
      ("aria-label", "TCP 通信拓扑"),
      ("viewBox", "0 0 \{graph.width} \{graph.height}"),
      (
        "style",
        "width:100%;min-width:\{graph.width}px;max-width:\{graph.width+90}px",
      ),
    ])
  }
  mount("diagram", [svg])
  if options_changed {
    mount("choose", labels)
  }
  mount("inspect", info)
  select_item(selected, reset)
}
