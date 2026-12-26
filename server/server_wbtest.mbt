///|
fn fixture() -> (@wire.Batch, @wire.Batch) {
  let r : @wire.Row = {
    src: "[192.0.2.1]:44",
    dst: "[192.0.2.2]:80",
    tx: 123UL,
    rx: 24UL,
    owner: Some({ name: "proc", pid: 3, start: 9UL, }),
    life: None,
    cookie: 1UL,
  }
  let a : @wire.Batch = {
    node: "a",
    window: 10UL,
    scan_ms: 25,
    rows: [r],
    report: None,
    services: None,
    listens: [],
  }
  (
    a,
    {
      ..a,
      node: "b",
      rows: [{ ..r, src: r.dst, dst: r.src, tx: r.rx, rx: r.tx, }],
    },
  )
}

///|
test "duplicate, conflict and precise deadline" {
  let store = Store::new(9UL)
  let (a, b) = fixture()
  assert_true(store.add(a, 10002UL) == 200)
  assert_true(store.add(a, 10003UL) == 200)
  assert_true(store.add({ ..a, scan_ms: 11, }, 10005UL) == 409)
  assert_true(store.add(b, 10649UL) == 200)
  assert_true(store.add(b, 10650UL) == 409)
  let f = merge(10UL, store.pending[10UL])
  assert_true(
    f.raw == 294UL && f.unique == 147UL && f.pairs == 1 && f.singles == 0,
  )
}

///|
test "partial report and different ACK counts" {
  let (a, b) = fixture()
  let f = merge(10UL, { "a": a })
  assert_true(f.unique == 147UL && f.singles == 1)
  let x = merge(10UL, {
    "a": a,
    "b": { ..b, rows: [{ ..b.rows[0], tx: 22UL, }], },
  })
  assert_true(x.unique == 145UL && x.skew == 1)
}

///|
test "ambiguous ownership of endpoint" {
  let (a, b) = fixture()
  let f = merge(10UL, { "a": a, "b": b, "c": { ..b, node: "c", } })
  assert_true(f.conflicts == 1 && f.unique == 0UL)
}

///|
test "loopback stays on node" {
  let (a, b) = fixture()
  let x = { ..a.rows[0], src: "[127.0.0.1]:1000", dst: "[127.0.0.1]:80", }
  let f = merge(10UL, {
    "a": { ..a, rows: [x], },
    "b": { ..b, rows: [{ ..x, src: x.dst, dst: x.src, }], },
  })
  assert_true(f.singles == 2 && f.pairs == 0)
}

///|
test "host order reverses endpoint labels and byte counters together" {
  let (a, b) = fixture()
  let f = merge(10UL, { "z": { ..a, node: "z", }, "b": b })
  let l = f.links[0]
  assert_true(l.left == "b" && l.right == "z" && l.ab == 24UL && l.ba == 123UL)
  assert_true(l.flows[0].a.has_prefix("b · ") && l.flows[0].ab == l.ab)
}

///|
test "single endpoint, listener without connections, empty next window" {
  let (a, b) = fixture()
  let f = merge(10UL, {
    "a": a,
    "b": { ..b, rows: [], listens: ["b  [::]:443  gateway #5"], },
  })
  assert_true(f.links[0].external && f.links[0].right == "[192.0.2.2]")
  assert_true(
    f.hosts[1].processes == ["gateway #5"] && f.hosts[1].ports.length() == 1,
  )
  let empty = merge(11UL, Map([]))
  assert_true(empty.links.is_empty() && empty.hosts.is_empty())
}

///|
test "topology retains all parallel connections beyond leaderboard" {
  let (a, b) = fixture()
  let x = Array::makei(110, fn(i) {
    { ..a.rows[0], src: "[192.0.2.1]:\{2000+i}", }
  })
  let y = x.map(r => { ..b.rows[0], dst: r.src, })
  let f = merge(10UL, { "a": { ..a, rows: x, }, "b": { ..b, rows: y, } })
  assert_true(
    f.edges.length() == 100 &&
    f.links.length() == 1 &&
    f.links[0].flows.length() == 110,
  )
  assert_true(f.links[0].ab + f.links[0].ba == f.unique)
}

///|
test "service evidence and process incarnations survive the preview limit" {
  let (a, b) = fixture()
  let flows = []
  let listener : @wire.Listener = {
    address: "192.0.2.2",
    protocol: "tcp",
    port: 80,
    owners: [],
  }
  let db = { ..b, services: Some([listener]), }
  ignore(merge(10UL, { "a": a, "b": db }, flows~))
  assert_true(flows[0].service == Some(flows[0].b))
  let row = a.rows[0]
  let owner = { ..row.owner.unwrap(), start: 19UL, }
  let rows = Array::makei(101, i => {
    ..row,
    owner: Some(owner),
    src: "[192.0.2.1]:\{i+1}",
  })
  let frame = merge(11UL, { "a": { ..a, rows, } }, flows~)
  assert_true(frame.edges.length() == 100 && flows.length() == 102)
  assert_true(flows[1].service is None && flows[1].a.owner != flows[0].a.owner)
  assert_true(flows[1].ab == 123UL && flows[1].ba == 24UL)
}
