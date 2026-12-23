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
