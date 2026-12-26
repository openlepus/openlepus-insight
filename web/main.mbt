///|
let shell : String =
  #|<svg style="position:absolute;width:0;height:0" id="symbols"></svg>
  #|<header><div class="brand"><svg width="32" height="32" viewBox="0 0 32 32" fill="none" stroke="#079680" stroke-width="3"><circle cx="16" cy="16" r="12" stroke-dasharray="65 11" transform="rotate(-25 16 16)"/><circle cx="16" cy="16" r="6.5" stroke-dasharray="32 9" transform="rotate(120 16 16)"/><circle cx="27" cy="10" r="3" fill="#079680" stroke="white" stroke-width="1.4"/></svg>OpenLepus <em>Insight</em></div>
  #|<label class="search"><svg class="icon"><use href="#searchicon"/></svg><input id="search" type="search" placeholder="搜索主机、IP、进程或端口" aria-label="搜索主机 IP 进程或端口"><kbd>/</kbd></label><div class="gap"></div><span class="zone" id="zone"></span></header>
  #|
  #|<main><div id="metrics"></div><section id="timeline"></section><div class="filters"><small id="coverage"></small><div class="gap"></div><select id="quality" aria-label="排行条件"><option value="">全部状态</option><option value="paired">双端</option><option value="single">单侧</option><option value="skew">计数差异</option><option value="unknown">归属未知</option><option value="closed">已关闭</option></select><select id="agentFilter" aria-label="Agent 状态"><option value="">全部 Agent</option><option value="online">在线</option><option value="impaired">受限</option><option value="delayed">延迟</option><option value="late">超时</option><option value="offline">离线</option><option value="recovered">恢复</option><option value="incomplete">分片缺失</option></select><input type="number" min="0" id="min" aria-label="最少 KiB" placeholder="最少 KiB"></div><div id="notice"></div><div class="work"><section id="stage"></section><section id="detail"></section></div><section id="ranking"></section></main>
  #|<dialog id="timebox"><form method="dialog"><strong>定位本地时间</strong><input type="time" id="when" step="1" required><div class="buttons"><button value="cancel" formnovalidate>取消</button><button value="go">定位</button></div></form></dialog><dialog id="popup"></dialog>

///|
fn draw() -> Unit {
  s.keys.clear()
  paint(
    "shell",
    (if s.show && s.selected != "" { "show " } else { "" }) +
    (if s.overlay { "overlay " } else { "" }) +
    (if s.compact { "compact" } else { "" }),
  )
  if s.now > 0 {
    overview()
    paint("timeline", chart())
  }
  paint("stage", diagram())
  paint("ranking", ranks())
  paint("detail", inspect_panel())
  if s.show && s.live && selected() is Some({ a, kind: 0, .. }) {
    let nodes = []
    if s.active.agents.get(a) is Some(agent) {
      nodes.push(agent_status(agent))
    }
    if s.active.hosts.get(a) is Some(h) {
      nodes.append(describe(h))
    }
    mount("extras", nodes)
  }
  if s.panel == 5 && s.live {
    mount(
      "agents",
      s.active.agents
      .values()
      .filter(a => agent_match(a.node) && match_text(a.node + " " + a.address))
      .map(agent_status)
      .to_array(),
    )
  }
  paint("popup", popup())
  sync()
}

///|
fn pin(a : Int32, b : Int32) -> Unit {
  s.live = false
  s.from = a.min(b)
  s.to = a.max(b)
  if s.to > s.end || first() < s.end - s.span + 1 {
    s.end = s.to.max(s.now - s.span + 1)
  }
  if s.to > available_end() {
    request("status", "status", 1)
  } else if s.history_end < s.to {
    backfill()
  }
  snapshot()
}

///|
fn reset_panel() -> Unit {
  s.panel = -1
  s.page = 0
  s.filter = ""
  s.flow = -1
}

///|
fn event(a : String, i : Int32, j : Int32) -> Unit {
  if s.now == 0 {
    return
  }
  match a {
    "hover" => {
      hover(i)
      return
    }
    "pick" => {
      guard i >= 0 && i < s.keys.length() else { return }
      s.selected = s.keys[i]
      s.show = true
      s.overlay = true
      s.compact = false
      s.focus = false
      load_selected()
    }
    "live" => {
      if old() {
        s.span = 300
        backfill()
      }
      reset_panel()
      if s.rank == 4 {
        s.rank = 2
      }
      s.live = true
      s.error = ""
      s.end = s.now
      s.from = s.now
      s.to = s.now
      s.overlay = false
      snapshot()
    }
    "span" => {
      let was = old()
      if s.span == i {
        return
      }
      s.span = i
      if was != old() {
        request("history", "", 0)
        backfill()
      }
      if old() {
        s.mode = 0
        s.expanded.clear()
        s.focus = false
        s.end = s.now / 60 * 60
        request("status", "status", 1)
        pin(s.end, s.end)
      } else if was {
        s.live = true
        s.end = s.now
        s.from = s.now
        s.to = s.now
        s.rank = 2
        reset_panel()
        snapshot()
      } else if !s.live && first() <= s.end - s.span {
        s.end = s.to
        if first() <= s.end - s.span {
          pin(s.to, s.to)
        }
      }
    }
    "step" => {
      let t = (s.to + i * bucket()).clamp(
        min=s.end - s.span + bucket(),
        max=s.end,
      )
      pin(t, t)
    }
    "time" => {
      let t = bucket_end(i, bucket())
      if old() && t > s.now {
        s.error = "所选分钟尚未结束"
      } else if t > s.now - (if old() { 86400 } else { 1800 }) && t <= s.now {
        s.end = if old() { s.now / 60 * 60 } else { s.now.min(t + s.span / 2) }
        pin(t, t)
      } else {
        s.error = "所选时间超出保留范围"
      }
    }
    "brush" => pin(moment(i), moment(j))
    "pause" => pin(s.to, s.to)
    "peak" => {
      if old() && i > s.now - 1800 {
        s.span = 300
        s.end = s.now.min(i + 150)
        backfill()
      }
      let t = bucket_end(i, bucket())
      pin(t, t)
    }
    "raw" => s.raw = !s.raw
    "mirror" => s.mirror = !s.mirror
    "close" => {
      s.show = false
      s.overlay = false
    }
    "dismiss" => s.flow = -1
    "hide" => s.remote = !s.remote
    "full" => s.compact = !s.compact
    "mode" => {
      s.mode = i
      s.expanded.clear()
      s.focus = false
    }
    "expand" =>
      if selected() is Some(v) {
        if opened(v.a) {
          s.mode = 0
          s.expanded.remove(v.a)
        } else {
          s.expanded[v.a] = true
        }
        s.overlay = false
      }
    "focus" => {
      s.focus = true
      s.mode = 1
      s.overlay = false
    }
    "fold" => s.folded = !s.folded
    "overview" => {
      reset_panel()
      if s.rank == 4 {
        s.rank = 2
      }
      load_flows()
    }
    "tab" | "metric" | "more" | "scope" | "detail" => {
      reset_panel()
      s.overlay = false
      s.folded = false
      if a == "tab" {
        s.rank = i
      } else {
        s.panel = if a == "detail" { 4 } else { i }
      }
      if a == "scope" || a == "detail" {
        s.filter = s.selected
      }
      if (s.panel == 6 || s.panel == 4 || (s.panel < 0 && s.rank == 4)) &&
        s.live {
        pin(s.now, s.now)
      } else {
        load_flows()
      }
    }
    "clear" => {
      s.filter = ""
      s.page = 0
      load_flows()
    }
    "flow" => s.flow = i
    "page" => {
      s.page = (s.page + i).max(0)
      load_flows()
    }
    "sort" => {
      s.asc = s.sort == i && !s.asc
      s.sort = i
      s.page = 0
      load_flows()
    }
    "search" => {
      s.query = field("search")
      s.min = (@string.parse_int(field("min")[:]) catch { _ => 0 }).clamp(
          min=0,
          max=2097151,
        ) *
        1024
      s.agent_filter = field("agentFilter")
      s.mask = field("quality")
      s.page = 0
      load_flows()
    }
    _ => return
  }
  draw()
}

///|
fn receive(k : String, body : String, code : Int32) -> Unit {
  apply_data(k, body, code) catch {
    _ => {
      s.loading = false
      s.error = "无法解析数据 · " + esc(k)
    }
  }
  draw()
}

///|
fn main {
  paint("app", shell)
  draw()
  start((a, i, j) => event(a, i, j), (k, b, c) => receive(k, b, c))
}
