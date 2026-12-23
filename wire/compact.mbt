///|
pub const COMPACT = "application/vnd.openlepus.insight.v1"

///|
priv struct Encoder {
  buf : Buffer
  hosts : Map[String, Int32]
  owners : Map[Owner, Int32]
}

///|
fn Encoder::text(self : Encoder, s : String) -> Unit {
  let bytes = @utf8.encode(s)
  self.buf.write_leb128(bytes.length().reinterpret_as_uint())
  self.buf.write_bytesview(bytes)
}

///|
/// A zero host index defines the next address. Port zero means a literal
/// endpoint, so even noncanonical legacy labels round trip unchanged.
fn Encoder::endpoint(self : Encoder, s : String) -> Unit {
  let mut host = s
  let mut code = 0
  if s.rev_find("]:") is Some(i) && i + 2 < s.length() {
    let digits = s[i + 2:]
    if digits.length() <= 5 && (digits.length() == 1 || digits[0] != 48) {
      let mut n = 0
      for j in 0..<digits.length() {
        let d = digits[j].to_int() - 48
        if d < 0 || d > 9 {
          n = 65536
          break
        }
        n = n * 10 + d
      }
      if n <= 65535 {
        host = s[:i + 1].to_owned()
        code = n + 1
      }
    }
  }
  match self.hosts.get(host) {
    Some(id) => self.buf.write_leb128(id.reinterpret_as_uint())
    None => {
      self.buf.write_byte(0)
      self.text(host)
      self.hosts[host] = self.hosts.length() + 1
    }
  }
  self.buf.write_leb128(code.reinterpret_as_uint())
}

///|
fn Encoder::owner(self : Encoder, o : Owner?) -> Unit {
  guard o is Some(p) else {
    self.buf.write_byte(0)
    return
  }
  match self.owners.get(p) {
    Some(id) => self.buf.write_leb128(id.reinterpret_as_uint())
    None => {
      self.buf.write_byte(1)
      self.buf.write_leb128(p.pid.reinterpret_as_uint())
      self.buf.write_leb128(p.start)
      self.text(p.name)
      self.owners[p] = self.owners.length() + 2
    }
  }
}

///|
/// One self-contained fragment. Metadata is identical to the JSON envelope.
pub fn pack(b : Batch) -> Bytes {
  let e : Encoder = {
    buf: Buffer(capacity=512 + b.rows.length() * 20),
    hosts: Map([]),
    owners: Map([]),
  }
  let buf = e.buf
  buf.write_bytesview(b"OLB1")
  buf.write_string_utf8(@json.to_json({ ..b, rows: [], }).stringify())
  buf.write_byte(10)
  buf.write_leb128(b.rows.length().reinterpret_as_uint())
  for r in b.rows {
    e.endpoint(r.src)
    e.endpoint(r.dst)
    e.owner(r.owner)
    buf.write_leb128(r.cookie)
    buf.write_leb128(r.tx)
    buf.write_leb128(r.rx)
    match r.life {
      None => buf.write_byte(0)
      Some(l) => {
        buf.write_byte(
          (1 + (if l.closed { 2 } else { 0 }) + (if l.reset { 4 } else { 0 })).to_byte(),
        )
        buf.write_leb128(l.instance)
        buf.write_leb128(l.ended_ns)
        e.text(l.role)
        e.owner(l.actor)
      }
    }
  }
  buf.to_bytes()
}

///|
priv struct Decoder {
  bytes : Bytes
  mut pos : Int32
  hosts : Array[String]
  owners : Array[Owner]
}

///|
fn Decoder::byte(self : Decoder) -> Int32 raise {
  guard self.pos < self.bytes.length() else { fail("truncated fragment") }
  let n = self.bytes[self.pos].to_int()
  self.pos += 1
  n
}

///|
fn Decoder::number(self : Decoder) -> UInt64 raise {
  let mut n = 0UL
  for i in 0..<10 {
    let b = self.byte()
    guard !(i == 9 && b > 1) && !(i > 0 && b == 0) else {
      fail("invalid ULEB128")
    }
    n = n | ((b & 127).to_uint64() << (i * 7))
    if b < 128 {
      return n
    }
  }
  fail("overflow")
}

///|
fn Decoder::index(self : Decoder, max : Int32) -> Int32 raise {
  let n = self.number()
  guard n <= max.to_uint64() else { fail("invalid length or reference") }
  n.to_int()
}

///|
fn Decoder::text(self : Decoder, max : Int32) -> String raise {
  let size = self.index(max)
  let start = self.pos
  guard size <= self.bytes.length() - start else { fail("truncated text") }
  self.pos += size
  @utf8.decode(self.bytes[start:self.pos])
}

///|
fn Decoder::endpoint(self : Decoder) -> String raise {
  let id = self.index(self.hosts.length())
  let host = if id == 0 {
    let s = self.text(128)
    self.hosts.push(s)
    s
  } else {
    self.hosts[id - 1]
  }
  let code = self.index(65536)
  if code == 0 {
    host
  } else {
    "\{host}:\{code-1}"
  }
}

///|
fn Decoder::owner(self : Decoder) -> Owner? raise {
  match self.index(self.owners.length() + 1) {
    0 => None
    1 => {
      let pid = self.index(2147483647)
      let start = self.number()
      let name = self.text(256)
      let p = { pid, start, name, }
      self.owners.push(p)
      Some(p)
    }
    id => Some(self.owners[id - 2])
  }
}

///|
/// Decode only complete fragments. Do not retain any dictionary across requests.
pub fn unpack(bytes : Bytes) -> Batch raise {
  guard bytes.length() <= 4194304 && bytes.has_prefix(b"OLB1") else {
    fail("invalid compact header")
  }
  let mut end = 4
  while end < bytes.length() && bytes[end] != 10 {
    end += 1
  }
  guard end < bytes.length() else { fail("missing header") }
  let b : Batch = @json.from_json(@json.parse(@utf8.decode(bytes[4:end])))
  guard b.rows.is_empty() else { fail("duplicate rows") }
  let d : Decoder = { bytes, pos: end + 1, hosts: [], owners: [], }
  let count = d.index(2048)
  for _ in 0..<count {
    let src = d.endpoint()
    let dst = d.endpoint()
    let owner = d.owner()
    let cookie = d.number()
    let tx = d.number()
    let rx = d.number()
    let flags = d.byte()
    let life = if flags == 0 {
      None
    } else {
      guard flags <= 7 && (flags & 1) == 1 else { fail("invalid flags") }
      let instance = d.number()
      let ended_ns = d.number()
      let role = d.text(32)
      let actor = d.owner()
      Some({
        instance,
        ended_ns,
        role,
        actor,
        closed: (flags & 2) != 0,
        reset: (flags & 4) != 0,
      })
    }
    b.rows.push({ src, dst, owner, cookie, tx, rx, life, })
  }
  guard d.pos == bytes.length() else { fail("trailing data") }
  b
}
