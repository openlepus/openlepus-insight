///|
extern "js" fn listen(update : (String) -> Unit) -> Unit =
  #| (update) => {
  #| const s=new EventSource("/events"), state=document.getElementById('state');
  #| s.onmessage=e=>{update(e.data);state.textContent="● 实时连接";state.style.color="#037e69"}
  #| s.onerror=()=>{state.textContent="○ 正在重连";state.style.color="#bb541d"}
  #| }

///|
extern "js" fn set(id : String, value : String) -> Unit =
  #| (id,value)=>{document.getElementById(id).textContent=value}

///|
extern "js" fn row(id : String, cells : FixedArray[String]) -> Unit =
  #| (id,cells)=>{const r=document.getElementById(id).insertRow();for(const c of cells)r.insertCell().textContent=c}

///|
extern "js" fn chart(raw : String, unique : String) -> Unit =
  #| (raw,unique)=>{document.getElementById("rawline").setAttribute("points",raw);document.getElementById("line").setAttribute("points",unique)}

///|
extern "js" fn stamp(s : String) -> String =
  #| s=>new Date(Number(s)*1000).toLocaleTimeString("zh-CN",{hour12:false})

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
  set("agents", f.nodes.join("      /      "))
  set("rows", "")
  for e in f.edges {
    let state = match e.status {
      "paired" => "已关联"
      "skew" => "计数差异"
      _ => "单侧"
    }
    row("rows", [e.a, e.b, size(e.ab), size(e.ba), state])
  }
  if f.edges.is_empty() {
    row("rows", ["等待稳定 TCP 连接…"])
  }
  set("ports", f.listeners.join("\n"))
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
  chart(a.join(" "), b.join(" "))
}

///|
fn main {
  let history = []
  let v : View = { current: None, selected: "", page: 0, keys: [], }
  install(fn(i) {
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
  })
  listen(fn(data) {
    render(v, history, data) catch {
      _ => set("summary", "无法解析数据")
    }
  })
}
