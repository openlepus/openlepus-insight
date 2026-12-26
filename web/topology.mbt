///|
fn external(id : String) -> Bool {
  id.has_prefix("external:")
}

///|
fn vertex(id : String) -> Vertex {
  (external(id), id)
}

///|
fn display(id : String) -> String {
  if external(id) {
    id[9:].to_owned()
  } else {
    id
  }
}

///|
fn opened(host : String) -> Bool {
  !old() && (s.mode == 1 || s.expanded.contains(host))
}

///|
fn match_text(text : String) -> Bool {
  s.query == "" || text.to_lower().contains(s.query.to_lower())
}

///|
fn badge(h : String) -> String {
  let a = s.active
  if external(h) {
    return "无 Agent"
  }
  if a.agents.get(h) is Some(state) {
    return esc(state.address)
  }
  if old() {
    return "分钟聚合"
  }
  esc(a.health.get(h).unwrap_or("未上报"))
}

///|
fn card(v : Item, point : Point, children : Array[Item]) -> String {
  let show = opened(v.a)
  let n = if show { children.length().min(5) } else { 0 }
  let h = 84 + n * 32
  let mut more = ""
  for i in 0..<n {
    let p = children[i]
    let name = esc(p.name)
    let col = if p.id == s.selected { "#c6efe6" } else { "#edf3f8" }
    more += "<g \{action("pick",register(p.id))} role='button' tabindex='0'><title>\{name} · \{rate(p.tx+p.rx)}</title><rect x='9' y='\{78+i*32}' width='158' height='28' fill='\{col}' rx='5'/><text x='17' y='\{97+i*32}' font-size='13'>\{esc(brief(p.name,19))}</text></g>"
  }
  let on = s.selected == v.id ||
    (selected() is Some({ a, kind: 1, .. }) && a == v.a)
  let matched = match_text(v.a + badge(v.a)) ||
    children
    .iter()
    .any(p => {
      match_text(
        p.name + " " + s.active.listening.get(p.p).unwrap_or([]).join(" "),
      )
    })
  let cls = if on { "sel" } else if !matched { "dim" } else { "" }
  let kind = if external(v.a) { "pc" } else { "server" }
  let state = s.active.health.get(v.a).unwrap_or("")
  let dot = if external(v.a) || state == "" {
    "#91a8b8"
  } else if state == "online" || state == "recovered" {
    "#079f80"
  } else {
    "#ec9835"
  }
  let d = if show && children.length() > n {
    "+\{children.length()-n} 进程"
  } else if old() {
    if external(v.a) {
      "外部"
    } else {
      "峰值 " + v.active.to_string()
    }
  } else {
    active_label(v) + " 连接"
  }
  let name = display(v.a)
  let identity = esc(key(vertex(v.a)))
  let addr = badge(v.a)
  let label = esc(brief(name, 14))
  (
    $|<g class="node \{cls}" data-node="\{identity}" data-x="\{point.x}" data-y="\{point.y}" transform="translate(\{point.x-88} \{point.y-h/2})" tabindex="0" role="button" aria-label="\{esc(name)}" \{action("pick",register(v.id))}>
    $|<rect class="body" width="176" height="\{h}" rx="11"/><title>\{esc(name)} · \{addr} · TX \{rate(v.tx)} · RX \{rate(v.rx)} · \{v.active} 连接</title><rect x="12" y="14" width="33" height="33" rx="8" fill="\{if on{"#d3f5ec"}else{"#edf3f8"}}"/>
    $|<use href="#\{kind}" x="18" y="20" width="21" height="21" color="#3d627b"/><text x="54" y="27" font-size="14" font-weight="650">\{label}</text><circle cx="162" cy="20" r="4.5" fill="\{dot}"/><text x="54" y="45" fill="#64788b" font-size="12">\{if addr.length()>17{"查看详情"}else{addr}}</text>
    $|<text x="12" y="68" font-size="13" font-weight="600" fill="#265475">\{rate(v.tx+v.rx)}</text><text x="164" y="68" text-anchor="end" font-size="11" fill="#61768c">\{d}</text>\{more}</g>
  )
}

///|
fn brief(t : String, n : Int32) -> String {
  if t.length() <= n {
    return t
  }
  let b = StringBuilder()
  for i, c in t {
    if i >= n - 1 {
      break
    }
    b.write_char(c)
  }
  b.to_string() + "…"
}

///|
fn diagram() -> String {
  let a = s.active
  let chosen = selected()
  let members : Map[String, Array[Item]] = Map([])
  for p in a.groups[1].values() {
    if !members.contains(p.a) {
      members[p.a] = []
    }
    members[p.a].push(p)
  }
  for x in members.values() {
    x.sort_by((x, y) => x.id.compare(y.id))
  }
  let visible : Map[String, Bool] = Map([])
  let pairs = []
  let lines = []
  let mut clipped = false
  let mut most = 0
  fn insert(n : String) -> Unit {
    if visible.length() >= 128 {
      clipped = true
      return
    }
    if s.remote || !external(n) {
      visible[n] = true
    }
  }
  if !s.focus {
    if chosen is Some(v) {
      insert(v.a)
      if v.b != "" {
        insert(v.b)
      }
    }
    let hosts = a.groups[0].keys().to_array()
    hosts.sort()
    for id in hosts {
      let n = a.groups[0][id].a
      if visible.length() >= 128 {
        clipped = true
        break
      }
      insert(n)
    }
  }
  let process = s.mode == 1 || !s.expanded.is_empty() || s.focus
  for g in [2, 3] {
    for r in a.groups[g].values() {
      if !s.remote && (external(r.a) || external(r.b)) {
        continue
      }
      if s.focus && !(chosen is Some(v) && related(v, r)) {
        continue
      }
      let detail = process && (opened(r.a) || opened(r.b) || s.focus)
      if (g == 3) != detail {
        continue
      }
      if lines.length() >= 512 {
        clipped = true
        break
      }
      if s.focus {
        insert(r.a)
        insert(r.b)
      }
      if !visible.contains(r.a) || !visible.contains(r.b) {
        continue
      }
      pairs.push((vertex(r.a), vertex(r.b)))
      lines.push(r)
    }
  }
  let hosts = visible.keys().to_array()
  hosts.sort()
  for n in hosts {
    if opened(n) {
      most = most.max(members.get(n).unwrap_or([]).length().min(5))
    }
  }
  let g = layout(hosts.map(vertex), pairs, pitch=176 + 32 * most)
  let nodes = StringBuilder()
  let links = StringBuilder()
  for n in hosts {
    if a.groups[0].get("h" + n) is Some(v) {
      let children = members.get(n).unwrap_or([])
      if opened(n) && children.length() > 5 {
        clipped = true
      }
      nodes.write_string(card(v, g.points[vertex(n)], children))
    }
  }
  fn slot(h : String, id : String) -> Int32 {
    if !opened(h) {
      return -1
    }
    let xs = members.get(h).unwrap_or([])
    for i in 0..<xs.length().min(5) {
      if xs[i].p == id {
        return i
      }
    }
    -1
  }
  let seen : Map[String, Int32] = Map([])
  for e in lines {
    let left = vertex(e.a)
    let right = vertex(e.b)
    let (d, x, y) = path(g.points[left], g.points[right])
    let id = pair(e.a, e.b)
    let lane = seen.get(id).unwrap_or(0)
    seen[id] = lane + 1
    let hot = chosen is Some(v) && (v.id == e.id || related(v, e))
    let col = if hot {
      "#009981"
    } else if (e.flags & 1) != 0 {
      "#879fba"
    } else {
      "#77a4d6"
    }
    let dash = if (e.flags & 1) != 0 { "6 5" } else { "none" }
    let title = esc(e.name) +
      " · → " +
      rate(e.tx) +
      " · ← " +
      rate(e.rx) +
      " · " +
      quality(e.flags)
    links.write_string(
      (
        $|<g class="edge" data-a="\{esc(key(left))}" data-b="\{esc(key(right))}" data-pa="\{slot(e.a,e.p)}" data-pb="\{slot(e.b,e.q)}" data-sep="\{lane}" tabindex="0" role="button" aria-label="\{title}" \{action("pick",register(e.id))}><title>\{title}</title>
        $|<path d="\{d}" stroke="transparent" stroke-width="22"/><path d="\{d}" stroke="\{col}" stroke-width="\{weight(e.tx+e.rx)}" stroke-dasharray="\{dash}"/>
        $|<g class="badge" transform="translate(\{x} \{y})"><rect x="-55" y="-13" width="110" height="26" rx="13" fill="\{if hot{col}else{"white"}}" stroke="\{col}"/><text y="4" text-anchor="middle" font-size="12" font-weight="600" fill="\{if hot{"white"}else{"#405f80"}}">↔ \{rate(e.tx+e.rx)}</text></g></g>
      ),
    )
  }
  let mode = if old() { "" } else { btn("mode", 1, "进程", on=s.mode == 1) }
  let reset = if s.focus || !s.expanded.is_empty() {
    btn("mode", 0, "重置")
  } else {
    ""
  }
  let actions = tool("zoom", 1, "plus", "放大") +
    tool("zoom", -1, "minus", "缩小") +
    tool("zoom", 0, "fit", "适应画布")
  let hide = if s.remote { "隐藏外部设备" } else { "显示外部设备" }
  let body = if hosts.is_empty() {
    "<div class=empty>\{if s.loading{"正在读取历史…"}else if s.now==0{"正在连接 Server…"}else if s.focus && chosen is None{"所选进程在该窗口无数据"}else{"该窗口无可见主机"}}</div>"
  } else {
    "<svg id='map' viewBox='0 0 \{g.width} \{g.height}' data-w='\{g.width}' data-h='\{g.height}' data-pitch='\{176+32*most}' aria-label='通信拓扑'><g id='viewport'>\{links.to_string()}\{nodes.to_string()}</g></svg>"
  }
  (
    $|<div class="bar"><strong>通信拓扑</strong><small>\{g.ids.length()} 台设备</small><div class="gap"></div>\{reset}<div class="segments">\{btn("mode",0,"主机",on=s.mode==0)}\{mode}</div>\{tool("hide",0,if s.remote{"eye"}else{"hidden"},hide)}\{tool("full",0,"full","切换大图")}</div>
    $|<div class="canvas">\{body}<div class="tools">\{actions}</div></div><div class="foot"><span>━━ 双端观测</span><span>┄┄ 单侧观测</span><div class="gap"></div>\{if clipped{"画布已限量 · 请用排行或聚焦查看"}else{"双向合计"}}</div>
  )
}
