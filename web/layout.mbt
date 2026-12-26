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
fn layout(
  hosts : Array[Vertex],
  links : Array[(Vertex, Vertex)],
  pitch~ : Int32 = 176,
) -> Diagram {
  let adj : Map[Vertex, Array[Vertex]] = Map([])
  for h in hosts {
    adj[h] = []
  }
  for (a, b) in links {
    if !adj.contains(b) {
      adj[b] = []
    }
    if !adj.contains(a) {
      adj[a] = []
    }
    adj[a].push(b)
    adj[b].push(a)
  }
  let points : Map[Vertex, Point] = Map([])
  let seen : Map[Vertex, Bool] = Map([])
  let ids = []
  let mut top = 0
  let mut left = 0
  let mut row_height = 0
  let max_width = if hosts.length() > 20 {
    2700
  } else if hosts.length() > 5 {
    1320
  } else {
    720
  }
  let mut width = 324
  for h in hosts {
    let start = h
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
    let gap = if levels.length() == 2 { 418 } else { 354 }
    let span = 228 + (levels.length() - 1) * gap
    if left > 0 && left + span > max_width {
      top += row_height
      left = 0
      row_height = 0
    }
    width = width.max(left + span)
    for i, level in levels {
      for j, v in level {
        points[v] = {
          x: left + 114 + i * gap,
          y: top + pitch / 2 + (height - level.length()) * pitch / 2 + j * pitch,
        }
      }
    }
    row_height = row_height.max(height * pitch + 24)
    left += span + 20
  }
  for (a, b) in links {
    if a != b && points[a].x == points[b].x {
      width = width.max(points[a].x + 232)
    }
  }
  { ids, points, width, height: (top + row_height).max(168), }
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

///|
fn key(v : Vertex) -> String {
  (if v.0 { "peer:" } else { "host:" }) + v.1
}

///|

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
