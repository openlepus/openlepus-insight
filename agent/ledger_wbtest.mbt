///|
fn terminal() -> Event {
  {
    src: "[::1]:4567",
    dst: "[::1]:80",
    cookie: 5UL,
    birth: 11UL,
    ended: 24UL,
    at: 25UL,
    terminal: true,
    active: true,
    actor: Some({ pid: 1, start: 10UL, name: "app", }),
    reset: false,
    tx: 130UL,
    rx: 51UL,
    tx_fin: 1UL,
    rx_fin: 1UL,
  }
}

///|
fn observed() -> Socket {
  {
    id: 5UL,
    ino: 42UL,
    local_ip: "::1",
    remote: "::1",
    sport: 4567,
    dport: 80,
    listen: false,
    info: true,
    tx: 101UL,
    rx: 20UL,
    owners: [terminal().actor.unwrap()],
  }
}

///|
test "zero cookie short lifetimes, repeated terminal, reset and rapid reuse" {
  let ledger = Ledger::new(10UL)
  let a = { ..terminal(), cookie: 0UL, }
  let b = {
    ..a,
    birth: 26UL,
    ended: 28UL,
    at: 28UL,
    reset: true,
    tx_fin: 0UL,
    rx_fin: 0UL,
  }
  let rows = ledger.reconcile([], [a, a, b], 30UL, false)
  assert_eq(rows.length(), 2)
  assert_true(rows[0].tx == 128UL && rows[0].rx == 50UL)
  assert_true(
    rows[1].tx == 129UL && rows[1].rx == 51UL && rows[1].life.unwrap().reset,
  )
  assert_true(rows[0].life.unwrap().instance != rows[1].life.unwrap().instance)
  assert_true(rows[0].owner is None && rows[0].life.unwrap().actor == a.actor)
}

///|
test "existing socket baseline and delayed destroy only charge the remaining bytes" {
  let l = Ledger::new(12UL)
  let a = observed()
  assert_true(l.reconcile([a], [], 13UL, false).is_empty())
  let b = { ..a, tx: 121UL, rx: 40UL, }
  let second = l.reconcile([b], [], 20UL, false)
  assert_eq(second[0].tx, 20UL)
  ignore(l.reconcile([], [], 25UL, false))
  let e = { ..terminal(), at: 33UL, }
  let tail = l.reconcile([], [e], 35UL, false)
  assert_true(tail[0].tx == 8UL && tail[0].rx == 10UL && l.late == 1)
  assert_true(l.reconcile([], [e], 36UL, false).is_empty())
}

///|
test "first snapshot after connect, shared and transferred descriptors and counter regression" {
  let l = Ledger::new(10UL)
  let a = observed()
  let e = terminal()
  let first = l.reconcile(
    [a],
    [{ ..e, terminal: false, cookie: 0UL, }],
    12UL,
    false,
  )
  assert_true(first[0].tx == 100UL && first[0].rx == 20UL)
  let other = { ..a.owners[0], start: 22UL, }
  let shared = { ..a, owners: [a.owners[0], other], tx: 110UL, }
  assert_true(l.reconcile([shared], [], 13UL, false)[0].owner is None)
  let moved = { ..a, owners: [other], tx: 120UL, }
  assert_true(l.reconcile([moved], [], 14UL, false)[0].owner is None)
  let regressed = l.reconcile([a], [], 15UL, false)
  assert_true(regressed[0].tx == 0UL && l.gaps == 1)
  let tail = l.reconcile([], [e], 25UL, false)
  assert_eq(tail[0].tx, 28UL)
}

///|
test "loss rebaselines uncertain lifetimes and recovers on the following sample" {
  let l = Ledger::new(1UL)
  let a = observed()
  let e = terminal()
  assert_true(
    l.reconcile([a], [{ ..e, cookie: 0UL, birth: 0UL, }], 30UL, true).is_empty(),
  )
  assert_true(l.gaps > 0)
  assert_eq(l.reconcile([{ ..a, tx: 105UL, }], [], 40UL, false)[0].tx, 4UL)
  assert_eq(l.gaps, 0)
}

///|
test "startup policy and HTTP retry classification" {
  assert_true(policy("auto", () => "attach -1") == (false, "attach -1"))
  assert_true(policy("native", () => "unexpected") == (false, ""))
  assert_true(policy("hybrid", () => "") == (true, ""))
  let rejected = try {
    ignore(policy("hybrid", () => "BTF"))
    false
  } catch {
    _ => true
  }
  assert_true(
    rejected &&
    transient(503) &&
    transient(0) &&
    !transient(409) &&
    !transient(401),
  )
}

///|
test "fragment numbering, empty reports, inventory and row order" {
  let meta : @wire.Report = {
    version: 2,
    agent_version: "0.2-dev",
    boot: "test",
    mode: "native",
    reason: "",
    events: [],
    reconciled: 2UL,
    lost: 0UL,
    failed: 0UL,
    late: 0,
    gaps: 0,
    omitted: 0,
    active: 0,
    closed: 0,
    unknown: 0,
    part: 0,
    parts: 1,
    records: 0,
  }
  let empty : @wire.Batch = {
    node: "a",
    window: 2UL,
    scan_ms: 1,
    rows: [],
    listens: ["port"],
    services: Some([]),
    report: Some(meta),
  }
  assert_eq(fragments(empty).length(), 1)
  let shared : @wire.Listener = {
    protocol: "tcp",
    address: "::",
    port: 443,
    owners: Array::make(128, terminal().actor.unwrap()),
  }
  let large = {
    ..empty,
    services: Some(Array::make(1024, shared)),
    listens: Array::make(1024, "共享"),
  }
  let capped = limit_inventory(large)
  assert_true(capped.listens.length() > 0 && capped.listens.length() < 1024)
  assert_eq(capped.report.unwrap().omitted, 1024 - capped.listens.length())
  assert_true(
    @wire.pack(capped).length() < 4194304 &&
    @utf8.encode(encode_part(capped)).length() < 4194304,
  )
  let rows : Array[@wire.Row] = Array::makei(10000, i => {
    src: "a",
    dst: "b",
    owner: None,
    cookie: i.to_uint64(),
    tx: 1UL,
    rx: 2UL,
    life: None,
  })
  let heavy = fragments(
    limit_inventory({
      ..large,
      rows,
      report: Some({ ..meta, records: 10000, }),
    }),
  )
  assert_eq(heavy[0].rows.length(), 2048)
  assert_eq(heavy[4].rows.length(), 1808)
  assert_eq(heavy[0].report.unwrap().omitted, heavy[4].report.unwrap().omitted)
  assert_true(
    @wire.pack(heavy[0]).length() < 4194304 &&
    @utf8.encode(encode_part(heavy[0])).length() < 4194304,
  )
  let parts = fragments({
    ..empty,
    rows,
    report: Some({ ..meta, records: 10000, }),
  })
  assert_eq(parts.length(), 5)
  for i, p in parts {
    let report = p.report.unwrap()
    assert_true(
      report.part == i && report.parts == 5 && report.records == 10000,
    )
    assert_eq(p.rows[0].cookie, (2048 * i).to_uint64())
    if i > 0 {
      assert_true(p.listens.is_empty() && p.services is None)
    }
  }
  assert_eq(parts[4].rows.length(), 1808)
}

///|
test "fast upload encoder round trips process labels and 64-bit counters" {
  let owner : @wire.Owner = { name: "进程\n\"\\", pid: 12, start: 9UL, }
  let r : @wire.Row = {
    src: "a\"",
    dst: "b",
    cookie: 0xffff_ffff_ffff_ffffUL,
    tx: 321UL,
    rx: 12UL,
    owner: Some(owner),
    life: None,
  }
  let b : @wire.Batch = {
    node: "n",
    window: 1UL,
    scan_ms: 2,
    rows: [
      r,
      r,
      {
        ..r,
        owner: None,
        life: Some({
          instance: 7UL,
          actor: Some(owner),
          role: "client",
          reset: false,
          closed: true,
          ended_ns: 13UL,
        }),
      },
    ],
    listens: [],
    services: None,
    report: None,
  }
  let decoded : @wire.Batch = @json.from_json(@json.parse(encode_part(b)))
  assert_true(decoded == b)
}

///|
test "known short lifetimes survive unrelated loss, tombstone expiry cannot revive them" {
  let l = Ledger::new(1UL)
  let e = terminal()
  let rows = l.reconcile([], [e], 30UL, true)
  assert_eq(rows.length(), 1)
  ignore(l.reconcile([], [], 31000000000UL, false))
  assert_true(l.reconcile([], [e], 32000000000UL, false).is_empty())
}

///|
test "connect between dumps survives one scan only, exit inside scan pays tail once" {
  let e = { ..terminal(), terminal: false, at: 11UL, cookie: 0UL, }
  let l = Ledger::new(10UL)
  ignore(l.reconcile([], [e, e], 12UL, false))
  let first = l.reconcile([observed()], [], 15UL, false, scan_start=12UL)
  assert_true(first[0].tx == 100UL && first[0].rx == 20UL)
  let end = { ..terminal(), ended: 14UL, }
  let tail = l.reconcile([], [end, end], 26UL, false)
  assert_true(tail.length() == 1 && tail[0].tx == 28UL && tail[0].rx == 30UL)
  for loss in [false, true] {
    let a = Ledger::new(10UL)
    ignore(a.reconcile([], [e], 12UL, false))
    ignore(a.reconcile([], [], 13UL, loss))
    assert_true(a.reconcile([observed()], [], 15UL, false).is_empty())
  }
  let b = Ledger::new(10UL)
  ignore(b.reconcile([], [e], 12UL, false))
  let next = { ..e, birth: 13UL, at: 13UL, }
  let r = b.reconcile([observed()], [next], 15UL, false)
  assert_eq(r[0].life.unwrap().instance, 13UL)
}

///|
test "exit after snapshot before dump completion, transferred holder remains unknown" {
  let l = Ledger::new(7UL)
  let a = observed()
  ignore(
    l.reconcile(
      [{ ..a, owners: [{ ..a.owners[0], pid: 8, }], }],
      [],
      15UL,
      false,
      scan_start=9UL,
    ),
  )
  let e = { ..terminal(), birth: 9UL, ended: 12UL, }
  let t = l.reconcile([], [e], 26UL, false)
  assert_true(t[0].owner is None && t[0].life.unwrap().actor == e.actor)
  assert_true(t[0].tx == 28UL && t[0].rx == 30UL)
}

///|
test "late start and rapid endpoint reuse preserve both socket lifetimes" {
  let l = Ledger::new(10UL)
  let e = { ..terminal(), terminal: false, at: 11UL, cookie: 0UL, }
  ignore(l.reconcile([], [], 12UL, false))
  let a = observed()
  assert_eq(l.reconcile([a], [e], 15UL, false)[0].tx, 100UL)
  let fresh = { ..e, birth: 16UL, at: 16UL, }
  let old = l.reconcile([{ ..a, tx: 108UL, }], [e, fresh], 17UL, false)
  assert_eq(old[0].tx, 7UL)
  let next = l.reconcile([{ ..a, id: 6UL, ino: 43UL, }], [], 19UL, false)
  assert_eq(next[0].tx, 100UL)
  assert_eq(next[0].life.unwrap().instance, 16UL)
}
