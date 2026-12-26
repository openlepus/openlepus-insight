///|
fn part(index : Int32) -> @wire.Batch {
  let (a, _) = fixture()
  let meta : @wire.Report = {
    version: 2,
    agent_version: "0.2-dev",
    boot: "boot-1",
    mode: "hybrid",
    reason: "",
    events: ["state"],
    reconciled: 10UL,
    lost: 0UL,
    failed: 0UL,
    gaps: 0,
    omitted: 0,
    late: 0,
    active: 2,
    closed: 0,
    unknown: 0,
    part: index,
    parts: 2,
    records: 2,
  }
  {
    ..a,
    report: Some(meta),
    rows: [{ ..a.rows[0], src: "[192.0.2.1]:\{index+10}", }],
  }
}

///|
test "legacy uploads omit all lifecycle and capability fields" {
  let data =
    #|{"node":"legacy","window":"10","scan_ms":12,"rows":[{"src":"a","dst":"b","cookie":"8","tx":"1","rx":"2"}],"listens":[]}
  let b : @wire.Batch = @json.from_json(@json.parse(data))
  assert_true(b.report is None && b.rows[0].life is None)
  let store = Store::new(9UL)
  assert_eq(store.add(b, 10010UL), 200)
  assert_eq(store.settle(10UL).unique, 3UL)
}

///|
test "out of order fragments commit once and conflicting replay cannot replace them" {
  let store = Store::new(9UL)
  let a = part(0)
  let b = part(1)
  assert_eq(store.add(b, 10010UL, bytes=123), 200)
  assert_eq(store.add(b, 10020UL, bytes=123), 200)
  assert_true(store.pending[10UL].is_empty())
  assert_eq(store.add({ ..b, rows: a.rows, }, 10030UL), 409)
  let m = a.report.unwrap()
  assert_eq(
    store.add({ ..a, report: Some({ ..m, boot: "reboot", }), }, 10040UL),
    409,
  )
  assert_eq(store.add({ ..a, report: Some({ ..m, part: 2, }), }, 10050UL), 400)
  assert_eq(store.add(a, 10100UL, bytes=101), 200)
  assert_eq(store.add(a, 10150UL, bytes=101), 200)
  let frame = store.settle(10UL)
  assert_eq(frame.agents[0].bytes, 224)
  assert_eq(frame.unique, 294UL)
  assert_true(store.pending.is_empty() && store.uploads.is_empty())
  assert_eq(store.add(a, 10660UL), 409)
  assert_eq(store.settle(11UL).agents[0].status, "late")
}

///|
test "partial vs delayed and offline nodes never carry rates across windows" {
  let store = Store::new(9UL)
  let (a, b) = fixture()
  ignore(store.add(part(0), 10010UL))
  ignore(store.add(b, 10020UL))
  let f = store.settle(10UL)
  assert_eq(f.agents[0].status, "incomplete")
  assert_eq(f.agents[1].status, "online")
  assert_true(f.hosts.length() == 1 && f.unique == 147UL)
  let next = store.settle(11UL)
  assert_eq(next.agents[0].status, "delayed")
  assert_eq(next.unique, 0UL)
  assert_eq(store.settle(13UL).agents[0].status, "offline")
  ignore(store.add({ ..b, window: 14UL, }, 14002UL))
  assert_eq(store.settle(14UL).agents[0].status, "recovered")
  assert_eq(store.add({ ..a, window: 17UL, }, 15000UL), 409)
}

///|
test "mixed collectors use reversed endpoints, not host-local cookies" {
  let (a, b) = fixture()
  let row = {
    ..a.rows[0],
    cookie: 0UL,
    life: Some(@wire.Lifecycle::{
      instance: 45UL,
      role: "client",
      actor: None,
      closed: true,
      reset: true,
      ended_ns: 123UL,
    }),
  }
  let frame = merge(10UL, { "a": { ..a, rows: [row], }, "b": b })
  assert_true(
    frame.pairs == 1 &&
    frame.unique == 147UL &&
    frame.edges[0].first is Some(l) &&
    l.reset,
  )
}

///|
test "reused tuple retains both local observations and flags the ambiguous group" {
  let (a, b) = fixture()
  let one : @wire.Lifecycle = {
    instance: 1UL,
    role: "client",
    actor: None,
    closed: true,
    reset: false,
    ended_ns: 9UL,
  }
  let x = { ..a.rows[0], life: Some(one), }
  let y = { ..x, life: Some({ ..one, instance: 2UL, }), }
  let f = merge(10UL, { "a": { ..a, rows: [x, y], }, "b": b })
  assert_true(f.conflicts == 1 && f.ambiguous.length() == 3 && f.unique == 0UL)
  let bad = merge(10UL, {
    "a": { ..a, rows: [x], },
    "b": { ..b, rows: [{ ..b.rows[0], life: Some(one), }], },
  })
  assert_true(bad.pairs == 0 && bad.conflicts == 1)
}

///|
test "report budgets and bad totals are enforced before settlement" {
  let store = Store::new(9UL)
  let a = part(0)
  let m = a.report.unwrap()
  assert_eq(
    store.add({ ..a, report: Some({ ..m, records: 1, }), }, 10000UL),
    400,
  )
  assert_eq(
    store.add({ ..a, report: Some({ ..m, parts: 33, }), }, 10000UL),
    400,
  )
  assert_eq(store.add(a, 10000UL, bytes=33554433), 429)
  assert_eq(store.add(a, 10000UL, bytes=500), 200)
  assert_eq(store.add(part(1), 10650UL), 409)
  assert_eq(store.settle(10UL).agents[0].status, "incomplete")
}

///|
test "compact and JSON fragments can be retried across formats" {
  let store = Store::new(9UL)
  let a = part(0)
  let b = part(1)
  let compact = @wire.pack(a)
  assert_eq(
    store.add(@wire.unpack(compact), 10010UL, bytes=compact.length()),
    200,
  )
  let replay : @wire.Batch = @json.from_json(@json.to_json(a))
  assert_eq(store.add(replay, 10015UL, bytes=1000), 200)
  assert_eq(store.add(b, 10020UL, bytes=50), 200)
  let frame = store.settle(10UL)
  assert_eq(frame.agents[0].bytes, compact.length() + 50)
  assert_eq(frame.unique, 294UL)
}

///|
test "late retry does not override complete window and missed ticks drain in order" {
  let store = Store::new(9UL)
  let (a, b) = fixture()
  let h = history()
  assert_eq(store.add(a, 10010UL), 200)
  assert_eq(store.add(b, 10020UL), 200)
  ignore(store.settle(11UL, sink=h))
  assert_eq(h.queue.map(q => q.0), [10UL, 11UL])
  assert_eq(h.dropped, 0UL)
  assert_eq(store.add(a, 12001UL), 409)
  assert_eq(store.add({ ..a, window: 12UL, }, 12020UL), 200)
  assert_eq(store.settle(12UL).agents[0].status, "recovered")
  ignore(store.settle(100000UL, sink=h))
  assert_eq(h.dropped, 99987UL)
}

///|
test "lifecycle actor is never substituted for an unknown holder" {
  let (a, _) = fixture()
  let r = a.rows[0]
  let x = {
    ..r,
    owner: None,
    life: Some({
      instance: 5UL,
      role: "client",
      actor: r.owner,
      closed: true,
      reset: false,
      ended_ns: 10UL,
    }),
  }
  let side : Side = { node: "a", row: x, }
  let ep = endpoint(r.src, Some(side), { "a": a })
  assert_true(ep.owner is None && process_key(ep, 10UL) == "")
  assert_true(name(side).contains("actor:"))
}
