///|
fn listen(
  pick : FuncRef[(Int32) -> Unit],
  update : FuncRef[(String) -> Unit],
  offline : FuncRef[() -> Unit],
) -> Unit = "dom" "listen"

///|
fn set(id : String, value : String) -> Unit = "dom" "set"

///|
fn connected(online : Bool) -> Unit = "dom" "connected"

///|
fn points(id : String, value : String) -> Unit = "dom" "points"

///|
fn stamp(s : String) -> String = "dom" "stamp"

///|
fn row(cells : Array[String]) -> Node {
  el("tr", cells.map(c => el("td", [Text(c)])))
}

///|
fn size(n : UInt64) -> String {
  if n < 1024UL {
    return "\{n} B"
  }
  let (scale, u) = if n < 1048576UL {
    (1024UL, "KiB")
  } else {
    (1048576UL, "MiB")
  }
  "\{n/scale}.\{(n%scale)*100UL/scale/10UL}\{(n%scale)*100UL/scale%10UL} \{u}"
}

///|
fn render(
  v : View,
  history : Array[(UInt64, UInt64)],
  data : String,
) -> Unit raise {
  let f : @wire.Frame = @json.from_json(@json.parse(data))
  let replay = v.current is Some(old) && old.window == f.window
  v.current = Some(f)
  render_map(v, f, false)
  set("time", stamp(f.window.to_string()))
  set("traffic", size(f.unique))
  set("raw", size(f.raw))
  set("nodes", f.nodes.length().to_string())
  set("pairs", f.pairs.to_string())
  set(
    "summary",
    "单侧 \{f.singles}　·　计数差异 \{f.skew}　·　冲突 \{f.conflicts}",
  )
  let issues = f.agents
    .filter(a => a.status != "online" && a.status != "recovered")
    .length()
  set(
    "health",
    if issues > 0 {
      "Agent 采集状态 · \{issues} 个节点需关注"
    } else {
      "Agent 采集状态"
    },
  )
  mount("agents", f.agents.map(agent_status))
  let rows = []
  for e in f.edges {
    let state = match e.status {
      "paired" => "已关联"
      "skew" => "计数差异"
      _ => "单侧"
    }
    rows.push(row([e.a, e.b, size(e.ab), size(e.ba), state + lifecycle(e)]))
  }
  if f.edges.is_empty() {
    rows.push(row(["等待稳定 TCP 连接…"]))
  }
  set("ports", f.listeners.join("\n"))
  mount("rows", rows)
  if replay {
    ignore(history.pop())
  }
  if history.length() >= 60 {
    ignore(history.remove(0))
  }
  history.push((f.raw, f.unique))
  let mut peak = 1UL
  for v in history {
    if v.0 > peak {
      peak = v.0
    }
  }
  let a = []
  let b = []
  for i, v in history {
    let x = (60 - history.length() + i) * 10
    a.push("\{x},\{105.0-v.0.to_double()*100.0/peak.to_double()}")
    b.push("\{x},\{105.0-v.1.to_double()*100.0/peak.to_double()}")
  }
  points("rawline", a.join(" "))
  points("line", b.join(" "))
}

///|
enum Msg {
  Pick(Int32)
  Frame(String)
  Offline
}

///|
let view : View = { current: None, selected: "", page: 0, keys: [], }

///|
let history : Array[(UInt64, UInt64)] = []

///|
fn dispatch(message : Msg) -> Unit {
  let v = view
  match message {
    Pick(i) => {
      guard v.current is Some(frame) else { return }
      if i == -1 {
        v.page -= 1
      } else if i == -2 {
        v.page += 1
      } else {
        v.page = 0
        v.selected = if i >= 0 && i < v.keys.length() { v.keys[i] } else { "" }
      }
      render_map(v, frame, true)
    }
    Frame(data) => {
      render(v, history, data) catch {
        _ => {
          set("summary", "无法解析数据")
          return
        }
      }
      connected(true)
      set("state", "● 实时连接")
    }
    Offline => {
      connected(false)
      set("state", "○ 正在重连")
    }
  }
}

///|
fn main {
  mount("app", dashboard())
  listen(i => dispatch(Pick(i)), data => dispatch(Frame(data)), () => {
    dispatch(Offline)
  })
}
