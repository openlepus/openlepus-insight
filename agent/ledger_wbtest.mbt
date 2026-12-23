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
  let rows : Array[@wire.Row] = Array::makei(10000, i => {
    src: "a",
    dst: "b",
    owner: None,
    cookie: i.to_uint64(),
    tx: 1UL,
    rx: 2UL,
    life: None,
  })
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
