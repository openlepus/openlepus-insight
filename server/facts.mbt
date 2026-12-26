///|
struct Total {
  id : Int32
  mut tx : UInt64
  mut rx : UInt64
  mut active : Int32
  mut opened : Int32
  mut closed : Int32
  mut quality : Int32
}

///|
fn total(id : Int32) -> Total {
  { id, tx: 0UL, rx: 0UL, active: 0, opened: 0, closed: 0, quality: 0, }
}

///|
fn Total::charge(
  self : Total,
  x : UInt64,
  y : UInt64,
  started : Bool,
  ended : Bool,
  q : Int32,
) -> Unit {
  self.tx += x
  self.rx += y
  if started {
    self.opened += 1
  }
  if ended {
    self.closed += 1
  } else {
    self.active += 1
  }
  self.quality = self.quality | q
}

///|
fn count(b : Buffer, i : Int32) -> Unit {
  number(b, i.to_uint64())
}

///|
fn counts(b : Buffer, t : Total) -> Unit {
  count(b, t.active)
  count(b, t.opened)
  count(b, t.closed)
  count(b, t.quality)
  b.write_byte(4)
}

///|
fn host_key(e : Endpoint) -> String {
  if e.host == "" {
    "external:" + e.ip
  } else {
    e.host
  }
}

///|
fn process_key(e : Endpoint, w : UInt64) -> String {
  guard e.owner is Some(o) else { return "" }
  // No boot evidence on legacy reports. Never assume continuity across windows.
  let boot = if e.boot == "" || o.start == 0UL { "legacy-\{w}" } else { e.boot }
  @json.to_json((e.host, boot, o.pid, o.start, o.name)).stringify()
}

///|
#derive(Eq, Hash)
struct LinkKey {
  a : String
  b : String
  pa : String
  pb : String
  service : String
  ip : String
  port : Int32
  side : Int32
}

///|
type SocketKey = (Endpoint, Endpoint)

///|
struct History {
  queue : Array[(UInt64, Bytes)]
  mut pending : Int32
  mut previous : Map[SocketKey, (UInt64, Int32)]
  mut last : UInt64
  mut committed : UInt64
  mut bytes : Int64
  mut pressure : Bool
  mut rolled : UInt64
  mut cleaned : UInt64
  readers : FixedArray[Bool]
  mut waiting : Int32
  mut ready : Bool
  mut dropped : UInt64
}

///|
fn history() -> History {
  {
    queue: [],
    pending: 0,
    previous: Map([]),
    last: 0UL,
    committed: 0UL,
    bytes: 0L,
    pressure: false,
    rolled: 0UL,
    cleaned: 0UL,
    readers: FixedArray::make(2, false),
    waiting: 0,
    ready: false,
    dropped: 0UL,
  }
}

///|
fn History::encode(
  self : History,
  f : @wire.Frame,
  flows : Array[Flow],
  summary? : Array[@wire.Relation],
) -> Bytes {
  let w = f.window
  let b = Buffer()
  ctext(b, "flow_tick")
  let origins = Buffer()
  let rels : Map[LinkKey, Total] = Map([])
  let metrics : Map[(String, String, String), Total] = Map([])
  let live : Map[SocketKey, (UInt64, Int32)] = Map([])
  let global = total(0)
  let mut healthy = 0
  for state in f.agents {
    if state.last == w {
      metrics[("host", state.node, "")] = total(0)
    }
    if state.status == "online" || state.status == "recovered" {
      healthy += 1
    }
  }
  let partial = if healthy != f.agents.length() ||
    f.conflicts > 0 ||
    f.hosts.is_empty() {
    8
  } else {
    0
  }
  global.quality = partial
  for i, flow in flows {
    let (k, a, z, x, y, q) = classify(flow, w, partial)
    let (svc, ip, port, side) = (k.service, k.ip, k.port, k.side)
    // Ownership may change during the socket lifetime. The tick's relationship
    // carries the current attribution independently from the origin.
    let key = ({ ..a, owner: None, }, { ..z, owner: None, })
    let started = self.last + 1UL == w &&
      !self.previous.contains(key) &&
      !(a.host == z.host && self.previous.contains((key.1, key.0))) &&
      (a.instance != 0UL || z.instance != 0UL)
    if !rels.contains(k) {
      rels[k] = total(rels.length())
    }
    let t = rels[k]
    t.charge(x, y, started, flow.closed, q)
    global.charge(x, y, started, flow.closed, q)
    fn add(
      kind : String,
      entity : String,
      peer : String,
      reverse : Bool,
    ) -> Unit {
      let id = (kind, entity, peer)
      if !metrics.contains(id) {
        metrics[id] = total(0)
      }
      metrics[id].charge(
        if reverse {
          y
        } else {
          x
        },
        if reverse {
          x
        } else {
          y
        },
        started,
        flow.closed,
        q,
      )
    }
    if a.host != "" {
      add("host", k.a, "", false)
    }
    if z.host != "" {
      add("host", k.b, "", true)
    }
    if k.pa != "" {
      add("process", k.pa, "", false)
    }
    if k.pb != "" {
      add("process", k.pb, "", true)
    }
    add("link", k.a, k.b, false)
    if side != 0 {
      add("service", svc, "\{ip}:\{port}", side == 2)
    }
    number(b, w)
    count(b, t.id)

    count(b, i)
    // Only reference durable origins. Dropping queued writes cannot orphan a tick.
    let (origin, slot) = match self.previous.get(key) {
      Some((ts, id)) if ts <= self.committed &&
        w >= ts &&
        w - ts < 60UL - (id % 20).to_uint64() => (ts, id)
      _ => {
        number(origins, w)
        count(origins, i)
        for e in [a, z] {
          field(origins, e.ip)
          count(origins, e.port)
          number(origins, e.cookie)
          number(origins, e.instance)
        }
        origins.write_byte(4)
        (w, i)
      }
    }
    if !flow.closed {
      live[key] = (origin, slot)
    }
    number(b, origin)
    count(b, slot)
    number(b, x)
    number(b, y)
    count(
      b,
      q | (if flow.closed { 16 } else { 0 }) | (if flow.reset { 32 } else { 0 }),
    )
    b.write_byte(4)
  }
  self.previous = live
  self.last = w
  b.write_byte(0)
  if origins.length() > 0 {
    ctext(b, "socket_origin")
    b.write_bytesview(origins.to_bytes())
    b.write_byte(0)
  }
  if !f.ambiguous.is_empty() {
    ctext(b, "conflict_1s")
    for i, side in f.ambiguous {
      number(b, w)
      count(b, i)
      field(b, side.node)
      field(b, @json.to_json(side.row).stringify())
      b.write_byte(4)
    }
    b.write_byte(0)
  }
  ctext(b, "relationship_1s")
  for k, t in rels {
    if summary is Some(out) {
      out.push(relation(k, t))
    }
    number(b, w)
    count(b, t.id)
    for s in [k.a, k.b, k.pa, k.pb, k.service, k.ip] {
      field(b, s)
    }
    count(b, k.port)
    count(b, k.side)
    number(b, t.tx)
    number(b, t.rx)
    counts(b, t)
  }
  b.write_byte(0)
  ctext(b, "metric_1s")
  if !f.hosts.is_empty() && (f.conflicts == 0 || !flows.is_empty()) {
    metrics[("global", "", "")] = global
  }
  for k, t in metrics {
    number(b, w)
    field(b, k.0)
    field(b, k.1)
    field(b, k.2)
    number(b, t.tx)
    number(b, t.rx)
    t.quality = t.quality | partial
    counts(b, t)
  }
  b.write_byte(0)
  ctext(b, "agent_1s")
  for state in f.agents {
    number(b, w)
    field(b, state.node)
    field(b, state.status)
    b.write_byte(4)
  }
  b.write_byte(0)
  ctext(b, "window_1s")
  number(b, w)
  number(b, f.raw)
  number(b, f.unique)
  for
    n in [
      f.pairs,
      f.singles,
      f.skew,
      f.conflicts,
      f.hosts.length(),
      f.agents.length(),
    ] {
    count(b, n)
  }
  counts(b, global)
  b.write_byte(0)
  b.to_bytes()
}

///|
fn classify(
  flow : Flow,
  w : UInt64,
  partial : Int32,
) -> (LinkKey, Endpoint, Endpoint, UInt64, UInt64, Int32) {
  let ha = host_key(flow.a)
  let hb = host_key(flow.b)
  let pa = process_key(flow.a, w)
  let pb = process_key(flow.b, w)
  let flip = (ha, pa) > (hb, pb)
  let a = if flip { flow.b } else { flow.a }
  let z = if flip { flow.a } else { flow.b }
  let x = if flip { flow.ba } else { flow.ab }
  let y = if flip { flow.ab } else { flow.ba }
  let (svc, ip, port, side) = match flow.service {
    Some(e) => (host_key(e), e.ip, e.port, if e == a { 1 } else { 2 })
    None => ("", "", 0, 0)
  }
  let k : LinkKey = {
    a: host_key(a),
    b: host_key(z),
    pa: if flip {
      pb
    } else {
      pa
    },
    pb: if flip {
      pa
    } else {
      pb
    },
    service: svc,
    ip,
    port,
    side,
  }
  let q = partial |
    (if flow.status == "single" {
      1
    } else if flow.status == "skew" {
      2
    } else {
      0
    }) |
    (if pa == "" || pb == "" { 4 } else { 0 })
  (k, a, z, x, y, q)
}

///|
fn relation(k : LinkKey, t : Total) -> @wire.Relation {
  {
    host_a: k.a,
    host_b: k.b,
    proc_a: k.pa,
    proc_b: k.pb,
    service_host: k.service,
    service_ip: k.ip,
    service_side: k.side,
    service_port: k.port,
    ab: t.tx,
    ba: t.rx,
    active: t.active,
    opened: t.opened,
    closed: t.closed,
    quality: t.quality,
  }
}

///|
/// Live fallback when storage admission fails before encoding.
fn live_only(
  w : UInt64,
  flows : Array[Flow],
  out : Array[@wire.Relation],
) -> Unit {
  let by_key : Map[LinkKey, Total] = Map([])
  for f in flows {
    let (k, _, _, x, y, q) = classify(f, w, 0)
    if !by_key.contains(k) {
      by_key[k] = total(0)
    }
    by_key[k].charge(x, y, false, f.closed, q)
  }
  for k, t in by_key {
    out.push(relation(k, t))
  }
}
