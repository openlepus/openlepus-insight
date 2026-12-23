///|
struct Side {
  node : String
  row : @wire.Row
}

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
    None => "?"
  }
  "\{s.node} · \{proc} · \{s.row.src}"
}

///|
fn loopback(s : String) -> Bool {
  s.has_prefix("[127.") || s.has_prefix("[::1]:")
}

///|
fn merge(window : UInt64, batches : Map[String, @wire.Batch]) -> @wire.Frame {
  let index : Map[(String, String, String), Pair] = Map([])
  let nodes = []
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
    if g.conflict {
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
          b: name(b),
          ab: a.row.tx,
          ba: b.row.tx,
          status: if diff {
            "skew"
          } else {
            "paired"
          },
        })
        connect(groups, a.node, b.node, false, edges[edges.length() - 1])
      }
      (Some(a), None) | (None, Some(a)) => {
        singles += 1
        unique += a.row.tx + a.row.rx
        edges.push({
          a: name(a),
          b: a.row.dst,
          ab: a.row.tx,
          ba: a.row.rx,
          status: "single",
        })
        let peer = if a.row.dst.rev_find("]:") is Some(i) && i > 0 {
          a.row.dst[:i + 1].to_owned()
        } else {
          a.row.dst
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

///|
struct Store {
  mut closed_window : UInt64
  pending : Map[UInt64, Map[String, @wire.Batch]]
  mut data : String
}

///|
fn Store::add(self : Store, batch : @wire.Batch, now : UInt64) -> Int32 {
  let w = batch.window
  if batch.node == "" ||
    batch.node.length() > 100 ||
    batch.rows.length() > 20000 {
    return 400
  }
  if w <= self.closed_window ||
    w > now / 1000UL + 1UL ||
    w < (now - 650UL) / 1000UL + 1UL {
    return 409
  }
  if !self.pending.contains(w) {
    self.pending[w] = Map([])
  }
  let buf = self.pending[w]
  if buf.get(batch.node) is Some(old) {
    return if old == batch { 200 } else { 409 }
  }
  if buf.length() >= 128 {
    return 429
  }
  buf[batch.node] = batch
  200
}
