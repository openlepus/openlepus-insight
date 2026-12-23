///|
/// Small component tree. All dynamic labels are text nodes, never markup.
enum Node {
  Text(String)
  Element(String, Array[(String, String)], Array[Node])
}

///|
fn el(
  tag : String,
  children : Array[Node],
  id~ : String = "",
  cls~ : String = "",
  attrs~ : Array[(String, String)] = [],
) -> Node {
  if id != "" {
    attrs.push(("id", id))
  }
  if cls != "" {
    attrs.push(("class", cls))
  }
  Element(tag, attrs, children)
}

///|
fn begin(id : String) -> Unit = "dom" "begin"

///|
fn push(tag : String) -> Unit = "dom" "push"

///|
fn attr(name : String, value : String) -> Unit = "dom" "attr"

///|
fn text_node(value : String) -> Unit = "dom" "text"

///|
fn pop() -> Unit = "dom" "pop"

///|
fn commit() -> Unit = "dom" "commit"

///|
fn emit(node : Node) -> Unit {
  match node {
    Text(value) => text_node(value)
    Element(tag, attrs, children) => {
      push(tag)
      for pair in attrs {
        attr(pair.0, pair.1)
      }
      for child in children {
        emit(child)
      }
      pop()
    }
  }
}

///|
fn mount(id : String, children : Array[Node]) -> Unit {
  begin(id)
  for child in children {
    emit(child)
  }
  commit()
}

///|
fn card(label : String, id : String) -> Node {
  el("article", [el("small", [Text(label)]), el("b", [Text("—")], id~)])
}

///|
fn dashboard() -> Array[Node] {
  let columns = [
    "A · 节点 / 进程 / 端口", "B · 节点 / 进程 / 端口", "A → B",
    "B → A", "状态",
  ]
  [
    el("header", [
      el("div", [
        el("strong", [Text("OpenLepus Insight")]),
        el("span", [Text("连接中…")], id="state"),
      ]),
    ]),
    el("main", [
      el(
        "div",
        [
          el("h1", [Text("TCP 实时观测")]),
          el("span", [Text("等待采集窗口")], id="time"),
        ],
        cls="head",
      ),
      el(
        "div",
        [
          card("本秒去重流量", "traffic"),
          card("原始收发合计", "raw"),
          card("本秒上报节点", "nodes"),
          card("双端匹配连接", "pairs"),
        ],
        cls="cards",
      ),
      el(
        "section",
        [
          el("h2", [
            Text("网络拓扑"),
            el("select", [el("option", [Text("等待数据")])], id="choose", attrs=[
              ("aria-label", "选择节点或链路"),
            ]),
          ]),
          el(
            "div",
            [
              el(
                "div",
                [el("p", [Text("正在连接…")], cls="empty")],
                id="diagram",
                attrs=[("tabindex", "0")],
              ),
              el("aside", [], id="inspect", attrs=[
                ("aria-label", "拓扑详情"),
              ]),
            ],
            cls="workspace",
          ),
          el(
            "div",
            [
              Text(
                "线宽表示双向总流量　 ·　虚线为单侧观测　 ·　点击节点或连线查看详情",
              ),
            ],
            cls="legend",
          ),
        ],
        cls="topology",
      ),
      el("section", [
        el("h2", [
          Text("最近 60 个窗口"),
          el("small", [
            el("span", [Text("━ 去重")], cls="green"),
            Text("　"),
            el("span", [Text("┄ 原始")], cls="orange"),
          ]),
        ]),
        el(
          "svg",
          [
            el("polyline", [], id="rawline", attrs=[
              ("stroke", "#db9549"),
              ("stroke-dasharray", "4 4"),
            ]),
            el("polyline", [], id="line", attrs=[("stroke", "#009783")]),
          ],
          cls="trend",
          attrs=[("viewBox", "0 0 590 110"), ("preserveAspectRatio", "none")],
        ),
        el("details", [
          el("summary", [Text("Agent 采集状态")], id="health"),
          el("div", [], id="agents"),
        ]),
      ]),
      el("section", [
        el("h2", [
          Text("进程通信 · 流量前 100"),
          el("small", [], id="summary"),
        ]),
        el(
          "div",
          [
            el("table", [
              el("thead", [el("tr", columns.map(c => el("th", [Text(c)])))]),
              el("tbody", [], id="rows"),
            ]),
          ],
          cls="scroll",
        ),
      ]),
      el("section", [
        el("details", [
          el("summary", [Text("监听端口与进程")]),
          el("pre", [], id="ports"),
        ]),
      ]),
    ]),
  ]
}
