///|
fn process(o : @wire.Owner) -> String {
  "\{o.name} #\{o.pid}"
}

///|
fn host(b : @wire.Batch) -> @wire.Host {
  let processes : Map[String, Bool] = Map([])
  let ports = []
  for r in b.rows {
    if r.owner is Some(o) {
      processes[process(o)] = true
    } else if r.life is Some(l) && l.actor is Some(actor) {
      processes[process(actor) + " (" + l.role + ")"] = true
    }
  }
  // Preserve the v1 Agent wire format: node, endpoint, and owners separated by two spaces.
  let prefix = b.node + "  "
  for line in b.listens {
    let s = if line.has_prefix(prefix) {
      line[prefix.length():].to_owned()
    } else {
      line
    }
    ports.push(s)
    if s.find("  ") is Some(i) {
      let p = s[i + 2:].to_owned()
      if p != "" {
        processes[p] = true
      }
    }
  }
  let names = processes.keys().to_array()
  names.sort()
  ports.sort()
  { id: b.node, processes: names, ports, }
}

///|
type Groups = Map[(String, String, Bool), Array[@wire.Edge]]

///|
fn connect(
  groups : Groups,
  node : String,
  peer : String,
  external : Bool,
  e : @wire.Edge,
) -> Unit {
  let flip = !external && peer < node
  let key = if flip { (peer, node, false) } else { (node, peer, external) }
  if !groups.contains(key) {
    groups[key] = []
  }
  groups[key].push(
    if flip {
      {
        ..e,
        first: e.second,
        second: e.first,
        a: e.b,
        b: e.a,
        ab: e.ba,
        ba: e.ab,
      }
    } else {
      e
    },
  )
}

///|
fn topology(groups : Groups) -> Array[@wire.Link] {
  let links : Array[@wire.Link] = []
  for key, flows in groups {
    let mut ab = 0UL
    let mut ba = 0UL
    for e in flows {
      ab += e.ab
      ba += e.ba
    }
    flows.sort_by(fn(a, b) {
      let n = a.a.compare(b.a)
      if n == 0 {
        a.b.compare(b.b)
      } else {
        n
      }
    })
    links.push({ left: key.0, right: key.1, external: key.2, ab, ba, flows, })
  }
  links.sort_by(fn(x, y) {
    let n = x.left.compare(y.left)
    if n == 0 {
      x.right.compare(y.right)
    } else {
      n
    }
  })
  links
}
