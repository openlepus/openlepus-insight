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
  mut owners : Array[@wire.Owner]
}

///|
fn dump(v6 : Int32, rows : Array[Socket]) -> Unit raise {
  let fd = open_diag(v6)
  if fd < 0 {
    fail("diag_open rc=\{fd}")
  }
  defer ignore(close_fd(fd))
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
      local_ip: canonical(@utf8.decode_lossy(addr(0))),
      remote: canonical(@utf8.decode_lossy(addr(1))),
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
    r.owners = []
    if r.ino != 0UL {
      index[r.ino] = r
    }
  }
  let rc = proc_begin()
  if rc < 0 {
    fail("open /proc rc=\{rc}")
  }
  let mut scanned = 0
  while true {
    let pid = proc_pid()
    if pid == 0 {
      break
    }
    if proc_open(pid) == 0 {
      continue
    }
    scanned += 1
    let mut owner : @wire.Owner? = None
    while true {
      let key = proc_socket()
      if key == 0UL {
        break
      }
      if index.get(key) is Some(r) {
        if owner is None {
          owner = Some({
            pid,
            start: start_ticks(),
            name: @utf8.decode_lossy(comm()),
          })
        }
        if owner is Some(o) && !r.owners.contains(o) {
          r.owners.push(o)
        }
      }
    }
  }
  scanned
}

///|
fn scan(peer : String) -> Array[Socket] raise {
  let rows = snapshot().filter(r => peer == "*" || r.listen || r.remote == peer)
  ignore(resolve(rows))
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
      cookie: r.id,
      tx: r.tx - p.tx,
      rx: r.rx - p.rx,
    })
  }
  { node, window, scan_ms, rows, listens, }
}

///|
fn canonical(ip : String) -> String {
  if ip.has_prefix("::ffff:") && ip.contains(".") {
    ip[7:].to_owned()
  } else {
    ip
  }
}
