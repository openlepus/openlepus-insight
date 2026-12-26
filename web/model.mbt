///|
type Record = Map[String, Json]

///|
fn str(r : Record, k : String) -> String {
  match r.get(k) {
    Some(String(t)) => t
    Some(Number(n, ..)) => n.to_int().to_string()
    _ => ""
  }
}

///|
fn num(r : Record, k : String) -> Int32 {
  @string.parse_int(str(r, k)[:]) catch {
    _ => 0
  }
}

///|
fn bytes(r : Record, k : String) -> UInt64 {
  @string.parse_uint64(str(r, k)[:]) catch {
    _ => 0UL
  }
}

///|
fn esc(t : String) -> String {
  t
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="'", new="&#39;")
}

///|
fn fmt(v : UInt64) -> String {
  let mut x = v
  let mut i = 0
  let mut part = 0UL
  while x >= 1024UL && i < 5 {
    part = x % 1024UL * 100UL / 1024UL
    x = x / 1024UL
    i += 1
  }
  if i == 0 {
    return "\{v} B"
  }
  let u = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"][i]
  "\{x}.\{if part<10UL{"0"}else{""}}\{part} \{u}"
}

///|
fn who(id : String) -> (String, String) {
  if id == "" {
    return ("", "未知进程")
  }
  try {
    let a : Array[Json] = @json.from_json(@json.parse(id))
    guard a.length() == 5 else { return ("", "未知进程") }
    (
      if a[0] is String(host) {
        host
      } else {
        ""
      },
      (if a[4] is String(name) { name } else { "?" }) + " #" + a[2].stringify(),
    )
  } catch {
    _ => ("", "未知进程")
  }
}

///|
fn pair(a : String, b : String) -> String {
  @json.to_json((a, b)).stringify()
}

///|
fn quality(q : Int32) -> String {
  let labels = []
  for
    i, t in [
      "单侧", "计数差异", "归属未知", "覆盖不全", "明细缩短",
    ] {
    if (q & (1 << i)) != 0 {
      labels.push(t)
    }
  }
  if labels.is_empty() {
    "双端"
  } else {
    labels.join(" · ")
  }
}

///|
struct Item {
  id : String
  kind : Int32
  a : String
  b : String
  p : String
  q : String
  svc : String
  ip : String
  port : Int32
  name : String
  mut tx : UInt64
  mut rx : UInt64
  mut active : Int32
  mut closed : Int32
  mut opened : Int32
  mut flags : Int32
}

///|
fn item(
  kind : Int32,
  a : String,
  b~ : String = "",
  p~ : String = "",
  q~ : String = "",
  svc~ : String = "",
  ip~ : String = "",
  port~ : Int32 = 0,
) -> Item {
  let name = match kind {
    0 => a
    1 => who(p).1
    2 => a + " ↔ " + b
    _ => who(p).1 + " ↔ " + who(q).1
  }
  let id = match kind {
    0 => "h" + a
    1 => "p" + p
    2 => "l" + pair(a, b)
    _ => "r" + @json.to_json((a, b, p, q, svc, ip, port)).stringify()
  }
  {
    id,
    kind,
    a,
    b,
    p,
    q,
    svc,
    ip,
    port,
    name,
    tx: 0UL,
    rx: 0UL,
    active: 0,
    closed: 0,
    opened: 0,
    flags: 0,
  }
}

///|
struct Sample {
  tx : UInt64
  rx : UInt64
  raw : UInt64
  peak : UInt64
  peak_ts : Int32
  active : Int32
  observed : Int32
  flags : Int32
  conflicts : Int32
}

///|
struct Snapshot {
  groups : Array[Map[String, Item]]
  agents : Map[String, @wire.AgentState]
  health : Map[String, String]
  listening : Map[String, Array[String]]
  hosts : Map[String, @wire.Host]
}

///|
fn blank() -> Snapshot {
  {
    groups: Array::makei(4, _ => Map([])),
    agents: Map([]),
    health: Map([]),
    listening: Map([]),
    hosts: Map([]),
  }
}

///|
fn Snapshot::intern(self : Snapshot, row : Item) -> Item {
  let g = self.groups[row.kind]
  if !g.contains(row.id) {
    g[row.id] = row
  }
  g[row.id]
}

///|
fn Item::add(self : Item, r : @wire.Relation, reverse~ : Bool = false) -> Unit {
  self.tx += if reverse { r.ba } else { r.ab }
  self.rx += if reverse { r.ab } else { r.ba }
  self.active += r.active
  self.closed += r.closed
  self.opened += r.opened
  self.flags = self.flags | r.quality
}

///|
fn Snapshot::aggregate(self : Snapshot, rs : Array[@wire.Relation]) -> Unit {
  for r in rs {
    let a = r.host_a
    let b = r.host_b
    self.intern(item(0, a)).add(r)
    self.intern(item(0, b)).add(r, reverse=true)
    if r.proc_a != "" {
      self.intern(item(1, a, p=r.proc_a)).add(r)
    }
    if r.proc_b != "" {
      self.intern(item(1, b, p=r.proc_b)).add(r, reverse=true)
    }
    self.intern(item(2, a, b~)).add(r)
    self
    .intern(
      item(
        3,
        a,
        b~,
        p=r.proc_a,
        q=r.proc_b,
        svc=r.service_host,
        ip=r.service_ip,
        port=r.service_port,
      ),
    )
    .add(r)
  }
}

///|
fn Snapshot::inventory(self : Snapshot, rows : Array[Record]) -> Unit {
  for r in rows {
    let id = str(r, "entity")
    let v = match str(r, "kind") {
      "host" => item(0, id)
      "process" => item(1, who(id).0, p=id)
      "link" => item(2, id, b=str(r, "peer"))
      _ => continue
    }
    v.tx = bytes(r, "tx")
    v.rx = bytes(r, "rx")
    v.active = num(r, "active")
    v.opened = num(r, "opened")
    v.closed = num(r, "closed")
    v.flags = num(r, "quality")
    self.groups[v.kind][v.id] = v
    if v.kind == 2 {
      if external(v.a) {
        let x = self.intern(item(0, v.a))
        x.tx += v.tx
        x.rx += v.rx
        x.flags = x.flags | v.flags
      }
      if external(v.b) {
        let x = self.intern(item(0, v.b))
        x.tx += v.rx
        x.rx += v.tx
        x.flags = x.flags | v.flags
      }
    }
  }
}

///|
fn Snapshot::lookup(self : Snapshot, id : String) -> Item? {
  for g in self.groups {
    if g.get(id) is Some(x) {
      return Some(x)
    }
  }
  None
}

///|
struct State {
  mut now : Int32
  mut end : Int32
  mut from : Int32
  mut to : Int32
  mut span : Int32
  mut live : Bool
  mut refill : Bool
  mut connected : Bool
  mut mirror : Bool
  mut raw : Bool
  mut mode : Int32
  mut focus : Bool
  mut show : Bool
  mut overlay : Bool
  mut compact : Bool
  mut folded : Bool
  mut remote : Bool
  mut sort : Int32
  mut asc : Bool
  mut rank : Int32
  mut panel : Int32
  mut page : Int32
  mut filter : String
  mut query : String
  mut selected : String
  mut active : Snapshot
  mut latest : Snapshot
  mut flows : Array[Record]
  mut flow : Int32
  mut min : Int32
  mut mask : String
  mut agent_filter : String
  mut rolled : Int32
  mut waiting_snapshot : Bool
  mut history_end : Int32
  mut trend_end : Int32
  mut committed : Int32
  mut available : Bool
  mut pressure : Bool
  mut dropped : String
  mut loading : Bool
  mut error : String
  mut flow_error : String
  mut series_error : String
  mut truncated : Bool
  expanded : Map[String, Bool]
  timeline : Map[Int32, Sample]
  minutes : Map[Int32, Sample]
  points : Map[Int32, Sample]
  keys : Array[String]
}

///|
let s : State = {
  now: 0,
  end: 0,
  from: 0,
  to: 0,
  span: 300,
  live: true,
  refill: true,
  connected: false,
  mirror: true,
  raw: false,
  mode: 0,
  focus: false,
  show: true,
  overlay: false,
  compact: false,
  folded: false,
  remote: true,
  sort: 0,
  asc: false,
  rank: 2,
  panel: -1,
  page: 0,
  filter: "",
  query: "",
  selected: "",
  active: blank(),
  latest: blank(),
  flows: [],
  flow: -1,
  min: 0,
  mask: "",
  agent_filter: "",
  rolled: 0,
  waiting_snapshot: false,
  history_end: 0,
  trend_end: 0,
  committed: 0,
  available: false,
  pressure: false,
  dropped: "",
  loading: false,
  error: "",
  flow_error: "",
  series_error: "",
  truncated: false,
  expanded: Map([]),
  timeline: Map([]),
  minutes: Map([]),
  points: Map([]),
  keys: [],
}

///|
fn old() -> Bool {
  s.span == 86400
}

///|
fn bucket() -> Int32 {
  if old() {
    60
  } else {
    1
  }
}

///|
fn first() -> Int32 {
  s.from - bucket() + 1
}

///|
fn range() -> Bool {
  s.from != s.to
}

///|
fn available_end() -> Int32 {
  if old() {
    s.rolled.min(s.committed)
  } else {
    s.committed
  }
}

///|
fn bucket_end(t : Int32, width : Int32) -> Int32 {
  (t - 1) / width * width + width
}

///|
fn series() -> Map[Int32, Sample] {
  if old() {
    s.minutes
  } else {
    s.timeline
  }
}

///|
fn selected() -> Item? {
  s.active.lookup(s.selected)
}

///|
fn register(id : String) -> Int32 {
  s.keys.push(id)
  s.keys.length() - 1
}

///|
fn rate(v : UInt64) -> String {
  if range() || old() {
    fmt(v)
  } else {
    fmt(v / bucket().to_uint64()) + "/s"
  }
}

///|
fn short() -> Bool {
  old() ||
  first() <= s.now - 300 ||
  (s.pressure && first() <= s.now - 60) ||
  shortened()
}

///|
fn shortened() -> Bool {
  if old() {
    return false
  }
  for t in s.from..<(s.to + 1) {
    if s.timeline.get(t) is Some(p) && (p.flags & 16) != 0 {
      return true
    }
  }
  false
}

///|
fn related(v : Item, e : Item) -> Bool {
  match v.kind {
    0 => v.a == e.a || v.a == e.b
    1 => v.p == e.p || v.p == e.q
    2 => v.a == e.a && v.b == e.b
    _ => v.id == e.id
  }
}

///|
fn target(v : Item) -> String {
  match v.kind {
    0 => "host=" + encode(v.a)
    1 => "process_id=" + encode(v.p)
    2 => "host=" + encode(v.a) + "&other=" + encode(v.b)
    _ => {
      let mut f = "host=" + encode(v.a) + "&other=" + encode(v.b)
      for
        (k, val) in [
          ("proc_a", v.p),
          ("proc_b", v.q),
          ("svc", v.svc),
          ("svc_ip", v.ip),
        ] {
        f += "&" + k + "=" + encode("." + val)
      }
      f + "&svc_port=\{v.port}"
    }
  }
}
