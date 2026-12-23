///|
fn message() -> @wire.Batch {
  let owner : @wire.Owner = {
    pid: 123,
    start: 0xffff_ffff_ffff_ffffUL,
    name: "服务\n\"",
  }
  let row : @wire.Row = {
    src: "[::1]:65535",
    dst: "[192.0.2.1]:0",
    owner: Some(owner),
    cookie: 0xffff_ffff_ffff_ffffUL,
    tx: 0x8000_0000_0000_0000UL,
    rx: 127UL,
    life: Some({
      instance: 128UL,
      role: "server",
      actor: Some(owner),
      closed: true,
      reset: true,
      ended_ns: 321UL,
    }),
  }
  {
    node: "n",
    window: 8UL,
    scan_ms: 0,
    report: None,
    listens: ["a"],
    services: Some([
      { protocol: "tcp", address: "::", port: 80, owners: [owner], },
    ]),
    rows: [
      row,
      { ..row, src: "[::1]:09", dst: "legacy", owner: None, life: None, },
      row,
    ],
  }
}

///|
test "dictionary addresses, identities, literal labels and full width counters" {
  let b = message()
  let bytes = @wire.pack(b)
  assert_true(@wire.unpack(bytes) == b)
  assert_true(@wire.pack(@wire.unpack(bytes)) == bytes)
  let empty = { ..b, rows: [], }
  assert_true(@wire.unpack(@wire.pack(empty)) == empty)
  let full = { ..b, rows: Array::make(2048, b.rows[0]), }
  assert_true(@wire.unpack(@wire.pack(full)) == full)
  assert_true(@wire.pack(full).length() < 2048 * 64)
}

///|
fn rejects(bytes : Bytes) -> Bool {
  try {
    ignore(@wire.unpack(bytes))
    false
  } catch {
    _ => true
  }
}

///|
test "malformed frames fail without indexing outside the body" {
  let b = message()
  let bytes = @wire.pack(b)
  for i in 0..<bytes.length() {
    assert_true(rejects(bytes[:i].to_owned()))
  }
  assert_true(rejects(bytes + b"\x00"))
  let empty = @wire.pack({ ..b, rows: [], })
  let header = empty[:empty.length() - 1].to_owned()
  for
    suffix in [
      b"\x01\x01", b"\x80\x00", b"\x81\x10", b"\x01\x00\x01\xff", b"\xff\xff\xff\xff\xff\xff\xff\xff\xff\x02",
      b"\x01\x00\x00\x00\x01\x00\x02", b"\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x08",
    ] {
    assert_true(rejects(header + suffix))
  }
  assert_true(rejects(b"OLB2" + bytes[4:].to_owned()))
}
