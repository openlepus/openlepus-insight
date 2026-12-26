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
