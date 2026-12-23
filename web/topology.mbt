///|
struct View {
  mut current : @wire.Frame?
  mut selected : String
  mut keys : Array[String]
  mut page : Int32
}

///|
extern "js" fn install(pick : (Int32) -> Unit) -> Unit =
  #| pick=>{
  #| const diagram=document.getElementById('diagram')
  #| function choose(e){const item=e.target.closest('[data-index]');if(item){e.preventDefault();pick(+item.dataset.index)}}
  #| diagram.onclick=choose
  #| diagram.onkeydown=e=>{if(e.key===' '||e.key==='Enter')choose(e)}
  #| document.getElementById("choose").onchange=e=>pick(+e.target.value)
  #| document.getElementById("inspect").onclick=e=>{const el=e.target.closest('[data-step]');if(el)pick(+el.dataset.step)}
  #| }

///|
extern "js" fn draw(
  graph : String,
  options : String,
  selection : Int32,
  panel : String,
  reset : Bool,
) -> Unit =
  #| (graph,options,selection,panel,reset)=>{
  #| const el=id=>document.getElementById(id), svg=el('diagram'),sel=el('choose'),info=el('inspect')
  #| const focus=svg.contains(document.activeElement)?document.activeElement.dataset.index:null
  #| const previous=info.scrollTop,active=info.contains(document.activeElement)?document.activeElement.dataset.step:null
  #| svg.innerHTML=graph
  #| const chosen=svg.querySelector(".selected")
  #| if(reset&&chosen){const a=chosen.getBoundingClientRect(),b=svg.getBoundingClientRect();svg.scrollLeft+=a.left-b.left+(a.width-b.width)/2;svg.scrollTop+=a.top-b.top+(a.height-b.height)/2}
  #| if(focus!=null)svg.querySelector('[data-index="'+focus+'"]')?.focus({preventScroll:true})
  #| if(sel._options!==options){sel.innerHTML=options;sel._options=options}
  #| sel.value=String(selection)
  #| info.innerHTML=panel;info.scrollTop=reset?0:previous
  #| if(active)info.querySelector('[data-step="'+active+'"]')?.focus({preventScroll:true})
  #| if(reset&&window.innerWidth<800)info.scrollIntoView({block:'nearest'})
  #| }

///|
fn describe(h : @wire.Host) -> String {
  let lines = [
    "<small>节点详情</small><h3>\{esc(h.id)}</h3><h4>TCP 进程　\{h.processes.length()}</h4>",
  ]
  for p in h.processes {
    lines.push("<div class='item'>\{esc(p)}</div>")
  }
  if h.processes.is_empty() {
    lines.push("未识别到进程")
  }
  lines.push("<h4>监听端口　\{h.ports.length()}</h4>")
  for p in h.ports {
    lines.push("<div class='item'>\{esc(p)}</div>")
  }
  if h.ports.is_empty() {
    lines.push("无监听端口")
  }
  lines.join("")
}

///|
fn describe_link(l : @wire.Link, v : View) -> String {
  let count = l.flows.length()
  v.page = v.page.min((count - 1) / 20).max(0)
  let left = esc(l.left)
  let right = esc(l.right)
  let lines = [
    "<small>链路详情 · \{count} 条 TCP 连接</small><h3>\{left} ↔ \{right}</h3>",
    "<div class='rate'>A → B <strong>\{size(l.ab)}/s</strong></div><div class='rate'>B → A <strong>\{size(l.ba)}/s</strong></div>",
  ]
  if count > 20 {
    lines.push(
      "<div class='pages'><button data-step='-1'>上一页</button>\{v.page+1} / \{(count+19)/20}<button data-step='-2'>下一页</button></div>",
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
      "<div class='flow'><small>TCP \{i+1}\{note}</small><div>A　\{esc(e.a)}</div><div>B　\{esc(e.b)}</div><em>→ \{size(e.ab)}/s　← \{size(e.ba)}/s</em></div>",
    )
  }
  lines.join("")
}

///|
fn render_map(v : View, f : @wire.Frame, reset : Bool) -> Unit {
  let graph = layout(f)
  let keys = graph.ids.map(key)
  for l in f.links {
    keys.push(link_key(l))
  }
  v.keys = keys
  let labels = ["<option value='-3'>选择节点或链路</option>"]
  let mut selected = -3
  let mut info = "<small>实时拓扑</small><h3>\{f.hosts.length()} 个节点 · \{f.links.length()} 条链路</h3><p>点击节点查看进程和监听端口。点击连线查看通信双方及每条连接的收发流量。</p>"
  if v.selected != "" {
    info = "<small>当前窗口</small><h3>暂无此项数据</h3><p>节点或链路未上报，恢复后将自动更新。</p>"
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
    let title = esc(l.left + " ↔ " + l.right)
    labels.push("<option value='\{n}'>↔ \{title}</option>")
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
    let markup =
      $|<g class="link \{style}" role="button" tabindex="0" data-index="\{n}" aria-label="\{title} \{text}" aria-pressed="\{active}"><title>\{title} · \{l.flows.length()} TCP</title>
      $|<path class="hit" d="\{d}"/><path class="wire" d="\{d}" stroke-width="\{weight(volume)}"/>
      $|<rect x="\{x-53}" y="\{y-13}" width="106" height="26" rx="13"/><text x="\{x}" y="\{y+4}">\{text}</text></g>
    shapes.push(markup)
  }
  for i, id in graph.ids {
    let pos = graph.points[id]
    let name = esc(id.1)
    let active = v.selected == keys[i]
    let kind = if id.0 { "未上报" } else { "节点" }
    labels.push("<option value='\{i}'>\{kind} · \{name}</option>")
    if active {
      selected = i
      info = if id.0 {
        "<small>单侧观测</small><h3>\{name}</h3><p>仅识别到对端地址，无法确定其进程或监听端口。</p>"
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
    let markup =
      $|<g transform="translate(\{pos.x-77},\{pos.y-29})" class="host \{style}" tabindex="0" role="button" data-index="\{i}" aria-label="\{kind} \{name}" aria-pressed="\{active}"><title>\{name}</title>
      $|<rect width="154" height="58" rx="12"/><circle cx="16" cy="18" r="4"/><svg x="27" y="4" width="120" height="26"><text x="0" y="19">\{name}</text></svg>
      $|<text class="caption" x="12" y="44">\{caption} · \{traffic}/s</text></g>
    shapes.push(markup)
  }
  let svg = if keys.is_empty() {
    "<p class='empty'>等待 Agent 上报 TCP 数据…</p>"
  } else {
    let content =
      $|<svg aria-label="TCP 通信拓扑" viewBox="0 0 \{graph.width} \{graph.height}" style="width:100%;min-width:\{graph.width}px;max-width:\{graph.width+90}px">\{shapes.join("")}</svg>
    content
  }
  draw(svg, labels.join(""), selected, info, reset)
}
