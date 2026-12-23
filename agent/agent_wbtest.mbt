///|
test "dual-stack server and IPv4 client use compatible addresses" {
  assert_true(canonical("::ffff:192.0.2.1") == "192.0.2.1")
  assert_true(canonical("::1") == "::1")
}

///|
test "unstable identity cannot inherit a process name" {
  let r : Socket = {
    id: 4UL,
    ino: 9UL,
    local_ip: "a",
    remote: "b",
    sport: 3,
    dport: 4,
    listen: false,
    info: true,
    tx: 9UL,
    rx: 12UL,
    owners: [{ pid: 1, start: 1UL, name: "a", }],
  }
  let s = { ..r, owners: [{ pid: 1, start: 2UL, name: "a", }], tx: 10UL, }
  let t = batch("a", 1UL, 5, [r], [s])
  assert_true(
    t.rows.length() == 1 && t.rows[0].owner is None && t.rows[0].tx == 1UL,
  )
  assert_true(batch("a", 1UL, 5, [s], [r]).rows.is_empty())
}

///|
test "proc comm boundaries, start ticks and vanished records" {
  let stat = "42 (db) (x\n) S 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 999 20"
  guard parse_stat(42, stat) is Some(owner) else { fail("stat") }
  assert_true(owner.name == "db) (x?" && owner.start == 999UL)
  assert_true(
    parse_stat(41, stat) is None && parse_stat(42, "42 (gone) R") is None,
  )
  assert_true(socket_inode(b"socket:[789]") == Some(789UL))
  assert_true(
    socket_inode(b"socket:[789") is None && socket_inode(b"pipe:[789]") is None,
  )
}

///|
test "only kernel socket inodes with a matching diagnostic width are usable" {
  assert_eq(socket_inode(b"socket:[4294967295]"), Some(4294967295UL))
  for
    invalid in [
      b"", b"socket:[]", b"socket:[0]", b"socket:[12x]", b"socket:[4294967296]",
      b"socket:[10000000000]",
    ] {
    assert_true(socket_inode(invalid) is None)
  }
}
