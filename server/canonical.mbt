///|
#derive(Eq, Hash, ToJson)
struct Endpoint {
  host : String
  ip : String
  port : Int32
  boot : String
  owner : @wire.Owner?
  cookie : UInt64
  instance : UInt64
}

///|
#derive(ToJson)
struct Flow {
  a : Endpoint
  b : Endpoint
  service : Endpoint?
  ab : UInt64
  ba : UInt64
  status : String
  closed : Bool
  reset : Bool
}

///|
fn endpoint(
  address : String,
  side : Side?,
  batches : Map[String, @wire.Batch],
) -> Endpoint {
  let (ip, port) = if address.rev_find("]:") is Some(i) && i > 0 {
    (
      address[:i + 1].to_owned(),
      @string.parse_int(address[i + 2:]) catch {
        _ => 0
      },
    )
  } else {
    (address, 0)
  }
  match side {
    None =>
      { host: "", ip, port, boot: "", owner: None, cookie: 0UL, instance: 0UL, }
    Some(s) => {
      let life = s.row.life
      let owner = match (s.row.owner, life) {
        (None, Some(l)) if l.closed => l.actor
        _ => s.row.owner
      }
      {
        host: s.node,
        ip,
        port,
        boot: match batches[s.node].report {
          Some(m) => m.boot
          None => ""
        },
        owner,
        cookie: s.row.cookie,
        instance: match life {
          Some(l) => l.instance
          None => 0UL
        },
      }
    }
  }
}

///|
fn listening(e : Endpoint, batches : Map[String, @wire.Batch]) -> Bool {
  guard batches.get(e.host) is Some(b) && b.services is Some(xs) else {
    return false
  }
  xs
  .iter()
  .any(fn(s) {
    s.protocol == "tcp" &&
    s.port == e.port &&
    (
      s.address == e.ip ||
      "[" + s.address + "]" == e.ip ||
      (s.address == "0.0.0.0" && !e.ip.contains(":")) ||
      (s.address == "::" && e.ip.contains(":"))
    )
  })
}

///|
/// Keep service role independent of tuple ordering. Unknown is distinct from a client.
fn canonical(
  s : Side,
  other : Side?,
  edge : @wire.Edge,
  batches : Map[String, @wire.Batch],
) -> Flow {
  let a = endpoint(s.row.src, Some(s), batches)
  let b = endpoint(s.row.dst, other, batches)
  let mut left = listening(a, batches)
  let mut right = listening(b, batches)
  let mut closed = false
  let mut reset = false
  for i, life in [edge.first, edge.second] {
    if life is Some(l) {
      closed = closed || l.closed
      reset = reset || l.reset
      if l.role == "server" || l.role == "client" {
        if (i == 0) == (l.role == "server") {
          left = true
        } else {
          right = true
        }
      }
    }
  }
  let service = if left == right {
    None
  } else if left {
    Some(a)
  } else {
    Some(b)
  }
  {
    a,
    b,
    service,
    ab: edge.ab,
    ba: edge.ba,
    status: edge.status,
    closed,
    reset,
  }
}
