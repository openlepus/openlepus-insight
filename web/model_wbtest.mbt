///|
test "two observed directions, service separation and PID reuse" {
  let db = @json.to_json(("db", "boot", 12, "100", "postgres")).stringify()
  let client = @json.to_json(("app", "boot", 12, "101", "client")).stringify()
  let next = @json.to_json(("app", "boot", 12, "102", "client")).stringify()
  let r : @wire.Relation = {
    host_a: "app",
    host_b: "db",
    proc_a: client,
    proc_b: db,
    service_host: "db",
    service_ip: "[10.0.0.1]",
    service_port: 5432,
    service_side: 2,
    ab: 1048576UL,
    ba: 8388608UL,
    active: 1,
    opened: 1,
    closed: 0,
    quality: 0,
  }
  let a = blank()
  a.aggregate([r])
  let link = a.groups[2]["l" + pair("app", "db")]
  assert_eq(fmt(link.tx + link.rx), "9.00 MiB")
  assert_eq(a.groups[0]["hdb"].tx, r.ba)
  assert_eq(a.groups[1]["p" + client].rx, r.ba)
  assert_eq(who(db), ("db", "postgres #12"))
  a.aggregate([{ ..r, service_port: 5433, }, { ..r, proc_a: next, }])
  assert_eq(a.groups[3].length(), 3)
  assert_eq(a.groups[1].length(), 3)
  assert_eq(a.groups[0]["hdb"].active, 3)
  assert_eq(a.groups[1]["p" + client].active, 2)
}

///|
test "untrusted names are text, missing seconds differ from observed zero" {
  assert_eq(esc("<x '&\">"), "&lt;x &#39;&amp;&quot;&gt;")
  let r : Record = { "unique_bytes": "0", "reporting": 0 }
  assert_eq(sample(r).observed, 0)
  r["reporting"] = 1
  assert_eq(sample(r).observed, 1)
  assert_eq(sample(r).tx, 0UL)
  assert_eq(bytes({ "tx": "9007199254740993" }, "tx"), 9007199254740993UL)
}

///|
test "dense graph keeps host identities independent from ranking" {
  let vertices = Array::makei(50, i => vertex("node" + i.to_string()))
  let pairs = []
  for i, a in vertices {
    for j, b in vertices {
      if i < j {
        pairs.push((a, b))
      }
    }
  }
  let g = layout(vertices, pairs)
  assert_eq(g.ids.length(), 50)
  assert_eq(g.points.length(), 50)
}

///|
test "history removes committed holes and keeps the uncommitted tail" {
  let m = Map([])
  let v = sample({ "unique_bytes": "147", "reporting": 2 })
  m[101] = v
  m[103] = v
  reconcile_series(
    m,
    [
      { "ts": 100, "unique_bytes": "10", "reporting": 2 },
      { "ts": 102, "unique_bytes": "20", "reporting": 2 },
    ],
    103,
    102,
    1800,
  )
  assert_false(m.contains(101))
  assert_eq(m[102].tx, 20UL)
  assert_eq(m[103].tx, 147UL)
}

///|
test "manual time follows end-labelled minutes and rollup lags commit" {
  assert_eq(bucket_end(95, 60), 120)
  assert_eq(bucket_end(120, 60), 120)
  assert_eq(bucket_end(121, 1), 121)
  let span = s.span
  s.span = 86400
  s.committed = 121
  s.rolled = 60
  assert_eq(available_end(), 60)
  s.rolled = 120
  assert_eq(available_end(), 120)
  s.span = span
  s.committed = 0
  s.rolled = 0
}

///|
test "missing focused identity does not expose unrelated hosts" {
  s.mode = 1
  s.focus = true
  s.selected = "pabsent"
  s.active = blank()
  s.active.aggregate([
    {
      host_a: "C",
      host_b: "D",
      proc_a: "",
      proc_b: "",
      service_host: "",
      service_ip: "",
      service_port: 0,
      service_side: 0,
      ab: 1UL,
      ba: 0UL,
      active: 1,
      opened: 0,
      closed: 0,
      quality: 5,
    },
  ])
  assert_false(diagram().contains("host:C"))
  s.active = blank()
  s.focus = false
  s.mode = 0
  s.selected = ""
}
