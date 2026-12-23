///|
struct Socket {
  id : UInt64
  ino : UInt64
  local_ip : String
  remote : String
  sport : Int32
  dport : Int32
  listen : Bool
  info : Bool
  tx : UInt64
  rx : UInt64
  owners : Array[@wire.Owner]
}

///|
extern "C" fn ipv4(remote : Int32) -> UInt32 = "diag_ipv4"

///|
fn dump(v6 : Int32, rows : Array[Socket]) -> Unit raise {
  let fd = open_diag(v6)
  if fd < 0 {
    fail("diag_open rc=\{fd}")
  }
  defer ignore(close_fd(fd))
  // Intern only within this dump. Never cache socket or owner identity.
  let addresses : Map[UInt32, String] = Map([])
  fn address(side : Int32) -> String {
    if v6 != 0 {
      return canonical(@utf8.decode_lossy(addr(side)))
    }
    let key = ipv4(side)
    if addresses.get(key) is Some(s) {
      return s
    }
    let ip = @utf8.decode_lossy(addr(side))
    addresses[key] = ip
    ip
  }
  while true {
    let rc = next_diag(fd)
    if rc == 0 {
      break
    }
    if rc < 0 {
      fail("incomplete netlink dump rc=\{rc}")
    }
    rows.push({
      id: cookie(),
      ino: inode(),
      local_ip: address(0),
      remote: address(1),
      sport: port(0),
      dport: port(1),
      listen: state() == 10,
      info: valid() == 1,
      tx: acked(),
      rx: received(),
      owners: [],
    })
  }
}

///|
fn snapshot() -> Array[Socket] raise {
  let rows = []
  dump(0, rows)
  dump(1, rows)
  rows
}

///|
fn resolve(rows : Array[Socket]) -> Int32 raise {
  let index : Map[UInt64, Socket] = Map([])
  for r in rows {
    if r.ino != 0UL {
      index[r.ino] = r
    }
  }
  resolve_proc(index)
}

///|
fn scan(peer : String, profile : Bool) -> Array[Socket] raise {
  let start = mono_ns()
  let all = snapshot()
  let rows = if peer == "*" {
    all
  } else {
    all.filter(r => r.listen || r.remote == peer)
  }
  let dumped = mono_ns()
  ignore(resolve(rows))
  if profile {
    println(
      "profile sockets=\{rows.length()} diag_us=\{(dumped-start)/1000UL} proc_us=\{(mono_ns()-dumped)/1000UL}",
    )
  }
  rows
}

///|
fn batch(
  node : String,
  window : UInt64,
  scan_ms : Int32,
  before : Array[Socket],
  after : Array[Socket],
) -> @wire.Batch {
  let old : Map[UInt64, Socket] = Map([])
  for r in before {
    old[r.id] = r
  }
  let rows : Array[@wire.Row] = []
  let listens = []
  for r in after {
    if !r.listen && old.is_empty() {
      continue
    }
    let src = "[\{r.local_ip}]:\{r.sport}"
    if r.listen {
      let names = r.owners.map(o => "\{o.name} #\{o.pid}").join(",")
      listens.push("\{node}  \{src}  \{names}")
      continue
    }
    guard r.info && r.ino != 0UL && r.id != 0xffff_ffff_ffff_ffffUL else {
      continue
    }
    guard old.get(r.id) is Some(p) else { continue }
    guard p.info && !p.listen && p.ino == r.ino && p.tx <= r.tx && p.rx <= r.rx else {
      continue
    }
    let owner = if p.owners is [a] && r.owners is [b] && a == b {
      Some(a)
    } else {
      None
    }
    rows.push({
      src,
      dst: "[\{r.remote}]:\{r.dport}",
      owner,
      life: None,
      cookie: r.id,
      tx: r.tx - p.tx,
      rx: r.rx - p.rx,
    })
  }
  { node, window, scan_ms, rows, listens, report: None, services: None, }
}

///|
fn canonical(ip : String) -> String {
  if ip.has_prefix("::ffff:") && ip.contains(".") {
    ip[7:].to_owned()
  } else {
    ip
  }
}
