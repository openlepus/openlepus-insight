///|
type Side = @wire.Observation

///|
struct Pair {
  mut l : Side?
  mut r : Side?
  mut conflict : Bool
}

///|
fn name(s : Side) -> String {
  let proc = match s.row.owner {
    Some(o) => "\{o.name} #\{o.pid}"
    None =>
      match s.row.life {
        Some(l) if l.actor is Some(o) =>
          "? (actor: \{o.name} #\{o.pid}, \{l.role})"
        _ => "?"
      }
  }
  "\{s.node} · \{proc} · \{s.row.src}"
}

///|
fn loopback(s : String) -> Bool {
  s.has_prefix("[127.") || s.has_prefix("[::1]:")
}

///|
fn merge(
  window : UInt64,
  batches : Map[String, @wire.Batch],
  flows? : Array[Flow],
) -> @wire.Frame {
  let index : Map[(String, String, String), Pair] = Map([])
  let nodes = []
  let ambiguous : Array[Side] = []
  let hosts : Array[@wire.Host] = []
  let groups : Groups = Map([])
  let listeners = []
  let mut raw = 0UL
  for node, b in batches {
    hosts.push(host(b))
    nodes.push("\{node} · \{b.rows.length()} TCP · \{b.scan_ms} ms")
    for s in b.listens {
      listeners.push(s)
    }
    for row in b.rows {
      let scope = if loopback(row.src) || loopback(row.dst) { node } else { "" }
      let left = row.src < row.dst
      let key = if left {
        (scope, row.src, row.dst)
      } else {
        (scope, row.dst, row.src)
      }
      if !index.contains(key) {
        index[key] = { l: None, r: None, conflict: false, }
      }
      let g = index[key]
      raw += row.tx + row.rx
      if row.src == row.dst ||
        (left && g.l is Some(_)) ||
        (!left && g.r is Some(_)) {
        g.conflict = true
      }
      if left && g.l is Some(previous) {
        ambiguous.push(previous)
      }
      if !left && g.r is Some(previous) {
        ambiguous.push(previous)
      }
      if left {
        g.l = Some({ node, row, })
      } else {
        g.r = Some({ node, row, })
      }
    }
  }
  let mut pairs = 0
  let mut singles = 0
  let mut skew = 0
  let mut conflicts = 0
  let mut unique = 0UL
  let edges : Array[@wire.Edge] = []
  for _, g in index {
    if g.l is Some(a) &&
      g.r is Some(b) &&
      a.row.life is Some(x) &&
      b.row.life is Some(y) &&
      x.role != "unknown" &&
      x.role == y.role {
      g.conflict = true
    }
    if g.conflict {
      if g.l is Some(a) {
        ambiguous.push(a)
      }
      if g.r is Some(b) {
        ambiguous.push(b)
      }
      conflicts += 1
      continue
    }
    match (g.l, g.r) {
      (Some(a), Some(b)) => {
        pairs += 1
        let diff = a.row.tx != b.row.rx || b.row.tx != a.row.rx
        if diff {
          skew += 1
        }
        unique += a.row.tx + b.row.tx
        edges.push({
          a: name(a),
          first: a.row.life,
          b: name(b),
          second: b.row.life,
          ab: a.row.tx,
          ba: b.row.tx,
          status: if diff {
            "skew"
          } else {
            "paired"
          },
        })
        if flows is Some(out) {
          out.push(canonical(a, Some(b), edges[edges.length() - 1], batches))
        }
        connect(groups, a.node, b.node, false, edges[edges.length() - 1])
      }
      (Some(a), None) | (None, Some(a)) => {
        singles += 1
        unique += a.row.tx + a.row.rx
        edges.push({
          a: name(a),
          first: a.row.life,
          b: a.row.dst,
          second: None,
          ab: a.row.tx,
          ba: a.row.rx,
          status: "single",
        })
        let peer = if a.row.dst.rev_find("]:") is Some(i) && i > 0 {
          a.row.dst[:i + 1].to_owned()
        } else {
          a.row.dst
        }
        if flows is Some(out) {
          out.push(canonical(a, None, edges[edges.length() - 1], batches))
        }
        connect(groups, a.node, peer, true, edges[edges.length() - 1])
      }
      _ => ()
    }
  }
  edges.sort_by(fn(x, y) { (y.ab + y.ba).compare(x.ab + x.ba) })
  nodes.sort()
  hosts.sort_by(fn(a, b) { a.id.compare(b.id) })
  listeners.sort()
  // Only trim the live preview after computing the totals.
  {
    window,
    agents: [],
    ambiguous,
    hosts,
    links: topology(groups),
    nodes,
    listeners,
    raw,
    unique,
    pairs,
    singles,
    conflicts,
    skew,
    edges: if edges.length() > 100 {
      edges[:100].to_owned()
    } else {
      edges
    },
  }
}
