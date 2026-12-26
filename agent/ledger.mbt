///|
struct Event {
  src : String
  dst : String
  cookie : UInt64
  birth : UInt64
  ended : UInt64
  at : UInt64
  terminal : Bool
  active : Bool
  actor : @wire.Owner?
  reset : Bool
  tx : UInt64
  rx : UInt64
  tx_fin : UInt64
  rx_fin : UInt64
}

///|
struct Mark {
  socket : Socket
  birth : UInt64
  sampled_from : UInt64
  seen : UInt64
  actor : @wire.Owner?
  role : String
}

///|
struct Ledger {
  pending : Map[(String, String), Event]
  marks : Map[UInt64, Mark]
  closed : Map[(UInt64, String, String), UInt64]
  mut floor : UInt64
  mut previous_cutoff : UInt64
  mut cutoff : UInt64
  mut gaps : Int32
  mut late : Int32
}

///|
fn Ledger::new(now : UInt64) -> Ledger {
  {
    pending: Map([]),
    marks: Map([]),
    closed: Map([]),
    floor: now,
    previous_cutoff: now,
    cutoff: now,
    gaps: 0,
    late: 0,
  }
}

///|
fn endpoints(s : Socket) -> (String, String) {
  ("[\{s.local_ip}]:\{s.sport}", "[\{s.remote}]:\{s.dport}")
}

///|
fn Event::role(e : Event) -> String {
  if e.birth == 0UL {
    "unknown"
  } else if e.active {
    "client"
  } else {
    "server"
  }
}

///|
/// Reconcile terminal cumulative sequence counters with the last raw TCP_INFO
/// snapshot. SYN is in the active baseline. Subtract FIN only with evidence.
fn Ledger::finish(self : Ledger, e : Event) -> @wire.Row? {
  let id = (if e.birth == 0UL { e.cookie } else { e.birth }, e.src, e.dst)
  if self.closed.contains(id) {
    return None
  }
  if self.closed.length() >= 65536 {
    self.closed.clear()
    self.floor = self.cutoff
    self.gaps += 1
  }
  self.closed[id] = e.at
  if e.at <= self.cutoff || e.ended <= self.cutoff {
    self.late += 1
  }
  let mark = self.marks.get(e.cookie)
  let (tx, rx, owner) = match mark {
    Some(m) => {
      guard endpoints(m.socket) == (e.src, e.dst) &&
        (m.birth == 0UL || e.birth == m.birth) &&
        e.ended >= m.sampled_from else {
        self.gaps += 1
        return None
      }
      self.marks.remove(e.cookie)
      let holder = match m.socket.owners {
        [p] if Some(p) == e.actor => Some(p)
        _ => None
      }
      (m.socket.tx, m.socket.rx, holder)
    }
    None => {
      guard e.birth > self.floor && e.ended >= e.birth else {
        self.gaps += 1
        return None
      }
      (if e.active { 1UL } else { 0UL }, 0UL, None)
    }
  }
  guard e.tx >= tx + e.tx_fin && e.rx >= rx + e.rx_fin else {
    self.gaps += 1
    return None
  }
  Some({
    src: e.src,
    dst: e.dst,
    cookie: e.cookie,
    owner,
    tx: e.tx - tx - e.tx_fin,
    rx: e.rx - rx - e.rx_fin,
    life: Some({
      instance: if e.birth == 0UL {
        e.cookie
      } else {
        e.birth
      },
      role: e.role(),
      actor: e.actor,
      closed: true,
      reset: e.reset,
      ended_ns: e.ended,
    }),
  })
}

///|
/// Retain the last paid counter across FIN_WAIT and delayed destruction.
/// Overflow invalidates the charge floor so an evicted baseline cannot be
/// replaced with a full lifetime total.
fn Ledger::reconcile(
  self : Ledger,
  after : Array[Socket],
  events : Array[Event],
  now : UInt64,
  loss : Bool,
  scan_start? : UInt64,
) -> Array[@wire.Row] {
  self.gaps = 0
  self.late = 0
  let rows = []
  // A dump may miss sockets established while other families or procfs are scanned.
  let starts = self.pending
  let lower = scan_start.unwrap_or(now).max(self.cutoff).min(now)
  let dead : Map[UInt64, Bool] = Map([])
  if loss {
    self.floor = self.cutoff
    starts.clear()
  }
  for e in events {
    let key = (e.src, e.dst)
    if !e.terminal {
      if loss ||
        e.birth <= self.previous_cutoff ||
        self.closed.contains((e.birth, e.src, e.dst)) {
        continue
      }
      if starts.get(key) is Some(old) {
        if old.birth < e.birth {
          starts[key] = e
        }
      } else if starts.length() < 65536 {
        starts[key] = e
      } else {
        self.gaps += 1
      }
      continue
    }
    if starts.get(key) is Some(s) && s.birth == e.birth {
      starts.remove(key)
    }
    if e.cookie != 0UL {
      dead[e.cookie] = true
    }
    if self.finish(e) is Some(row) {
      rows.push(row)
    }
  }
  for id, at in self.closed {
    if at + 30000000000UL < now {
      self.closed.remove(id)
      self.floor = self.floor.max(at)
    }
  }
  for key, m in self.marks {
    if m.seen + 60000000000UL < now {
      self.marks.remove(key)
      self.floor = self.floor.max(m.seen)
      self.gaps += 1
    }
  }
  for r in after {
    if r.listen || dead.contains(r.id) {
      continue
    }
    guard r.info &&
      r.id != 0UL &&
      r.id != 0xffff_ffff_ffff_ffffUL &&
      r.ino != 0UL else {
      self.gaps += 1
      continue
    }
    let key = endpoints(r)
    let prior = self.marks.get(r.id)
    let start = match starts.get(key) {
      Some(e) if e.birth > self.floor && (e.cookie == 0UL || e.cookie == r.id) =>
        Some(e)
      _ => None
    }
    // A still-visible old socket must not consume the next lifetime's
    // cookie-less event. A duplicate start for this instance is harmless.
    if prior is None ||
      (prior is Some(p) && start is Some(e) && p.birth == e.birth) {
      starts.remove(key)
    }
    let mut m : Mark = {
      socket: r,
      birth: 0UL,
      sampled_from: lower,
      seen: now,
      actor: None,
      role: "unknown",
    }
    let mut owner = None
    let mut tx = r.tx
    let mut rx = r.rx
    if prior is Some(p) {
      let old = p.socket
      if old.ino == r.ino &&
        old.sport == r.sport &&
        old.dport == r.dport &&
        old.remote == r.remote &&
        old.local_ip == r.local_ip &&
        old.tx <= r.tx &&
        old.rx <= r.rx &&
        p.seen == self.cutoff {
        m = { ..p, socket: r, sampled_from: lower, seen: now, }
        tx = old.tx
        rx = old.rx
        if old.owners is [a] && r.owners is [b] && a == b {
          owner = Some(a)
        }
      } else {
        self.gaps += 1
      }
    } else if start is Some(e) && e.birth > self.floor {
      m = { ..m, birth: e.birth, actor: e.actor, role: e.role(), }
      tx = if e.active { 1UL } else { 0UL }
      rx = 0UL
      if r.owners is [p] && e.actor == Some(p) {
        owner = Some(p)
      }
    } else if self.cutoff != self.floor && !loss {
      self.gaps += 1
    }
    if self.marks.length() >= 65536 && prior is None {
      self.floor = now
      self.gaps += 1
      continue
    }
    self.marks[r.id] = m
    if prior is None && start is None {
      continue
    }
    if tx > r.tx {
      self.gaps += 1
      continue
    }
    rows.push({
      src: key.0,
      dst: key.1,
      cookie: r.id,
      owner,
      tx: r.tx - tx,
      rx: r.rx - rx,
      life: if m.birth == 0UL {
        None
      } else {
        Some({
          instance: m.birth,
          role: m.role,
          actor: m.actor,
          closed: false,
          reset: false,
          ended_ns: 0UL,
        })
      },
    })
  }
  // Only carry an unmatched start into the immediately following scan.
  for key in starts.keys().to_array() {
    if starts[key].birth <= self.cutoff {
      starts.remove(key)
      self.gaps += 1
    }
  }
  self.previous_cutoff = self.cutoff
  self.cutoff = now
  rows
}
