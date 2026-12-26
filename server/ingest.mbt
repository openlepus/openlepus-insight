///|
struct Assembly {
  address : String
  parts : Map[Int32, @wire.Batch]
  meta : @wire.Report?
  scan_ms : Int32
  mut bytes : Int32
  mut records : Int32
}

///|
struct Store {
  mut closed_window : UInt64
  pending : Map[UInt64, Map[String, @wire.Batch]]
  uploads : Map[UInt64, Map[String, Assembly]]
  health : Map[String, @wire.AgentState]
  rejected : Map[String, UInt64]
  mut summary : String
  mut data : String
}

///|
fn Store::new(window : UInt64) -> Store {
  {
    closed_window: window,
    pending: Map([]),
    uploads: Map([]),
    health: Map([]),
    rejected: Map([]),
    summary: "",
    data: "",
  }
}

///|
/// Accept a window atomically. Retain original decoded parts through cutoff
/// so a lost HTTP response can be retried without changing the result.
fn Store::add(
  self : Store,
  b : @wire.Batch,
  now : UInt64,
  bytes~ : Int32 = 0,
  address~ : String = "",
) -> Int32 {
  let w = b.window
  if b.node.is_empty() ||
    b.node.length() > 100 ||
    b.rows.length() > 20000 ||
    b.scan_ms < 0 {
    return 400
  }
  if w <= self.closed_window ||
    w > now / 1000UL + 1UL ||
    w * 1000UL + 650UL <= now {
    if self.health.contains(b.node) {
      self.rejected[b.node] = self.closed_window + 1UL
    }
    return 409
  }
  let (part, count, total, meta) = match b.report {
    None => (0, 1, b.rows.length(), None)
    Some(m) => {
      guard m.version == 2 &&
        !m.boot.is_empty() &&
        m.boot.length() <= 128 &&
        m.reason.length() <= 256 &&
        m.agent_version.length() <= 64 &&
        m.events.length() <= 16 &&
        m.events.iter().all(e => e.length() <= 64) &&
        m.omitted >= 0 &&
        m.gaps >= 0 &&
        m.late >= 0 &&
        m.unknown >= 0 &&
        m.active >= 0 &&
        m.closed >= 0 &&
        (m.mode == "native" || m.mode == "hybrid") &&
        m.parts > 0 &&
        m.parts <= 32 &&
        m.part >= 0 &&
        m.part < m.parts &&
        m.records >= 0 &&
        m.records <= 65536 &&
        (m.parts == 1 || !b.rows.is_empty()) &&
        (m.part == 0 || (b.listens.is_empty() && b.services is None)) else {
        return 400
      }
      (m.part, m.parts, m.records, Some({ ..m, part: 0, }))
    }
  }
  if !self.uploads.contains(w) {
    if self.uploads.length() >= 3 {
      return 429
    }
    self.uploads[w] = Map([])
    self.pending[w] = Map([])
  }
  let all = self.uploads[w]
  let a : Assembly = match all.get(b.node) {
    Some(a) => {
      if meta != a.meta || b.scan_ms != a.scan_ms {
        return 409
      }
      if a.parts.get(part) is Some(old) {
        return if b == old { 200 } else { 409 }
      }
      a
    }
    None => {
      if all.length() >= 128 {
        return 429
      }
      {
        address,
        meta,
        scan_ms: b.scan_ms,
        bytes: 0,
        records: 0,
        parts: Map([]),
      }
    }
  }
  let records = a.records + b.rows.length()
  let remaining = count - a.parts.length() - 1
  if records + remaining > total || (remaining == 0 && records != total) {
    return 400
  }
  let mut volume = bytes
  for _, other in all {
    volume += other.bytes
  }
  if volume > 67108864 || a.bytes + bytes > 33554432 {
    return 429
  }
  a.parts[part] = b
  a.bytes += bytes
  a.records = records
  all[b.node] = a
  if remaining == 0 {
    let first = a.parts[0]
    let rows = if count == 1 {
      first.rows
    } else {
      let joined = []
      for i in 0..<count {
        for row in a.parts[i].rows {
          joined.push(row)
        }
      }
      joined
    }
    self.pending[w][b.node] = { ..first, rows, }
  }
  200
}

///|
fn Store::settle(self : Store, w : UInt64, sink? : History) -> @wire.Frame {
  // At most three windows can be in flight. Never iterate over a clock jump.
  if w > self.closed_window + 1UL {
    let keys = self.uploads.keys().to_array()
    keys.sort()
    for t in keys {
      if t < w {
        ignore(self.settle_one(t, sink?))
      }
    }
  }
  self.settle_one(w, sink?)
}

///|
fn Store::settle_one(self : Store, w : UInt64, sink? : History) -> @wire.Frame {
  if sink is Some(h) && w > self.closed_window + 1UL {
    h.dropped += w - self.closed_window - 1UL
  }
  let complete = self.pending.get(w).unwrap_or(Map([]))
  let uploads = self.uploads.get(w).unwrap_or(Map([]))
  let states : Array[@wire.AgentState] = []
  for node, a in uploads {
    let old = self.health.get(node)
    let received = complete.contains(node)
    let last = if received {
      w
    } else {
      match old {
        Some(s) => s.last
        None => 0UL
      }
    }
    let status = if !received {
      "incomplete"
    } else if a.meta is Some(m) &&
      (
        m.omitted > 0 ||
        m.gaps > 0 ||
        m.lost > 0UL ||
        m.failed > 0UL ||
        m.late > 0 ||
        !m.reason.is_empty()
      ) {
      "impaired"
    } else if old is Some(s) &&
      ((s.status != "online" && s.status != "recovered") || s.last + 1UL != w) {
      "recovered"
    } else {
      "online"
    }
    let state : @wire.AgentState = {
      node,
      address: a.address,
      status,
      last,
      scan_ms: a.scan_ms,
      bytes: a.bytes,
      report: a.meta,
    }
    states.push(state)
    if old is Some(_) || self.health.length() < 512 {
      self.health[node] = state
    }
  }
  for node in self.health.keys().to_array() {
    if uploads.contains(node) {
      continue
    }
    let prev = self.health[node]
    if prev.last == 0UL || w > prev.last + 300UL {
      self.health.remove(node)
      continue
    }
    let status = if self.rejected.contains(node) {
      "late"
    } else if w >= prev.last + 3UL {
      "offline"
    } else {
      "delayed"
    }
    let state = { ..prev, status, bytes: 0, scan_ms: 0, report: None, }
    self.health[node] = state
    states.push(state)
  }
  self.rejected.clear()
  states.sort_by((a, b) => a.node.compare(b.node))
  for k in self.uploads.keys().to_array() {
    if k <= w {
      self.uploads.remove(k)
      self.pending.remove(k)
    }
  }
  self.closed_window = w
  let flows = []
  let frame = merge(w, complete, flows~)
  if sink is Some(h) {
    let relations = []
    h.offer({ ..frame, agents: states, }, flows, summary=relations)
    if relations.is_empty() && !flows.is_empty() {
      live_only(w, flows, relations)
    }
    let listening : Map[String, Array[String]] = Map([])
    for node, batch in complete {
      let boot = match batch.report {
        Some(m) => m.boot
        None => ""
      }
      for port in batch.services.unwrap_or([]) {
        for o in port.owners {
          let epoch = if boot == "" || o.start == 0UL {
            "legacy-\{w}"
          } else {
            boot
          }
          let id = @json.to_json((node, epoch, o.pid, o.start, o.name)).stringify()
          if !listening.contains(id) {
            listening[id] = []
          }
          listening[id].push("\{port.protocol} \{port.address}:\{port.port}")
        }
      }
    }
    let summary : @wire.Summary = {
      window: w,
      raw: frame.raw,
      unique: frame.unique,
      conflicts: frame.conflicts,
      agents: states,
      hosts: frame.hosts,
      relations,
      listening,
    }
    self.summary = @json.to_json(summary).stringify()
  }
  { ..frame, agents: states, }
}
