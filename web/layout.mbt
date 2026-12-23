///|
type Vertex = (Bool, String)

///|
struct Point {
  x : Int32
  y : Int32
}

///|
struct Diagram {
  ids : Array[Vertex]
  points : Map[Vertex, Point]
  width : Int32
  height : Int32
}

///|
fn ends(l : @wire.Link) -> (Vertex, Vertex) {
  ((false, l.left), (l.external, l.right))
}

// Each component uses BFS layers. Sort by identity, never by current traffic.

///|
fn layout(f : @wire.Frame) -> Diagram {
  let adj : Map[Vertex, Array[Vertex]] = Map([])
  for h in f.hosts {
    adj[(false, h.id)] = []
  }
  for l in f.links {
    let (a, b) = ends(l)
    if !adj.contains(b) {
      adj[b] = []
    }
    adj[a].push(b)
    adj[b].push(a)
  }
  let points : Map[Vertex, Point] = Map([])
  let seen : Map[Vertex, Bool] = Map([])
  let ids = []
  let mut top = 0
  let mut width = 324
  for h in f.hosts {
    let start = (false, h.id)
    if seen.contains(start) {
      continue
    }
    let levels = [[start]]
    seen[start] = true
    let mut height = 1
    for i = 0; i < levels.length(); i = i + 1 {
      let next = []
      for v in levels[i] {
        ids.push(v)
        for n in adj[v] {
          if !seen.contains(n) {
            seen[n] = true
            next.push(n)
          }
        }
      }
      if !next.is_empty() {
        levels.push(next)
        height = height.max(next.length())
      }
    }
    let gap = if levels.length() == 2 { 418 } else { 322 }
    width = width.max(228 + (levels.length() - 1) * gap)
    for i, level in levels {
      for j, v in level {
        points[v] = {
          x: 114 + i * gap,
          y: top + 84 + (height - level.length()) * 72 + j * 144,
        }
      }
    }
    top += height * 144 + 24
  }
  for l in f.links {
    let (a, b) = ends(l)
    if a != b && points[a].x == points[b].x {
      width = width.max(points[a].x + 220)
    }
  }
  { ids, points, width, height: top.max(168), }
}

///|
fn path(a : Point, b : Point) -> (String, Int32, Int32) {
  let mid = (a.y + b.y) / 2
  if a.x == b.x {
    if a.y == b.y {
      return ("M \{a.x-52} \{a.y-29} c -35 -58 139 -58 104 0", a.x, a.y - 63)
    }
    let x = a.x + 77
    return (
      "M \{x} \{a.y} C \{x+96} \{a.y} \{x+96} \{b.y} \{x} \{b.y}",
      x + 72,
      mid,
    )
  }
  let d = if a.x < b.x { 77 } else { -77 }
  let x = (a.x + b.x) / 2
  ("M \{a.x+d} \{a.y} C \{x} \{a.y} \{x} \{b.y} \{b.x-d} \{b.y}", x, mid)
}

///|
fn esc(s : String) -> String {
  s
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="'", new="&#39;")
}

///|
fn key(v : Vertex) -> String {
  (if v.0 { "peer:" } else { "host:" }) + v.1
}

///|
fn link_key(l : @wire.Link) -> String {
  let (a, b) = ends(l)
  "link:\{a.1.length()}:\{key(a)}\{key(b)}"
}

///|
fn weight(v : UInt64) -> Int32 {
  let mut n = v / 1024UL
  let mut width = 2
  while n > 0UL && width < 10 {
    width += 1
    n = n / 4UL
  }
  width
}
