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
fn heading(label : String, title : String) -> Array[Node] {
  [el("small", [Text(label)]), el("h3", [Text(title)])]
}

///|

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
