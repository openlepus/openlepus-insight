///|
async test "durable windows do not double charge replay or lose historical service evidence" {
  if @env.get_env_var("INSIGHT_LAB_DIR") is Some(dir) {
    measure(dir)
  }
  check_driver()
  check_holder_and_cutoff()
  check_gap()
  check_upgrade()
  defer close_db()
  let h = history()
  h.connect(":memory:")
  let (a, b) = fixture()
  let flows = []
  let db = {
    ..b,
    services: Some([
      { address: "0.0.0.0", protocol: "tcp", port: 80, owners: [], },
    ]),
  }
  let f = merge(10UL, { "a": a, "b": db }, flows~)
  let summary = []
  let data = h.encode(f, flows, summary~)
  let fallback = []
  live_only(f.window, flows, fallback)
  assert_eq(@json.to_json(summary), @json.to_json(fallback))
  h.persist(10UL, data)
  h.persist(10UL, data)
  assert_eq(
    execute(
      1,
      command("SELECT sum(ab+ba) FROM relationship_1s WHERE service_port=80"),
    ),
    "147",
  )
  assert_eq(
    execute(
      1,
      command("SELECT tx FROM metric_1s WHERE kind='host' AND entity='b'"),
    ),
    "24",
  )
  assert_eq(execute(1, command("select count(*) from retained_flow")), "1")
  assert_eq(execute(2, command("select cutoff from meta")), "10")
  for
    path in [
      "flows?agent=online", "inventory", "series", "health", "overview", "relationships",
      "flows?host=b&other=a&sort=total&search=proc&service_port=80&min_bytes=1",
    ] {
    let (code, body) = h.read(
      path + (if path.contains("?") { "&" } else { "?" }) + "start=10&end=10",
      10UL,
    )
    assert_eq(code, 200)
    if path != "health" && path != "flows?agent=online" {
      assert_false(body.contains("\"rows\":[]"))
    }
    if path == "relationships" {
      let result : Map[String, Json] = @json.from_json(@json.parse(body))
      let rows : Array[@wire.Relation] = @json.from_json(result["rows"])
      assert_eq(@json.to_json(rows), @json.to_json(summary))
    }
  }
  for
    path in [
      "flows?host=a&other=c", "flows?min_bytes=148", "flows?search=%27%20OR%201%3D1",
      "flows?service_port=81", "flows?quality=closed",
    ] {
    assert_eq(h.read(path, 10UL).1, "{\"end\":\"10\",\"rows\":[]}")
  }
  for
    path in [
      "flows?start=9", "flows?start=11&end=10", "flows?other=b", "flows?quality=bad",
      "flows?start=10&end=10&window=10",
    ] {
    assert_eq(h.read(path, 10UL).0, 400)
  }
  for i in 11..<23 {
    h.offer({ ..f, window: i.to_uint64(), }, flows)
  }
  assert_eq(h.queue.length(), 10)
  assert_eq(h.dropped, 2UL)
  assert_true(rss_mib() > 0)
  let collision = merge(41UL, { "a": { ..a, rows: [a.rows[0], a.rows[0]], } })
  h.persist(41UL, h.encode(collision, []))
  assert_true(h.read("conflicts?window=41", 41UL).1.contains("observation"))
  let silent = merge(50UL, {})
  h.persist(50UL, h.encode(silent, []))
  assert_eq(h.rolled, 0UL)
  h.maintain(":memory:", 60UL)
  assert_eq(h.rolled, 60UL)
  for
    path in [
      "bounds", "overview", "coverage", "flows", "relationships?service_port=80",
      "trends", "rankings", "hosts", "processes?host=a", "services", "topology",
    ] {
    let (code, _) = h.read(path, 60UL)
    assert_eq(code, 200)
  }
  assert_eq(
    execute(1, command("SELECT peak_total FROM trend_1m WHERE kind='global'")),
    "147",
  )
  h.committed = 60UL
  for
    path in [
      "series?step=60s&end=60&start=1", "inventory?step=60s&end=60&start=1",
    ] {
    assert_eq(h.read(path, 60UL).0, 200)
  }
  let minute = h.read("inventory?step=60s&end=60&start=1", 60UL).1
  assert_true(minute.contains("\"tx\":\"24\""))
  assert_true(minute.contains("\"rx\":\"123\""))
  assert_eq(h.read("overview?limit=1800", 60UL).0, 200)
  assert_eq(h.read("series?limit=1801", 60UL).0, 400)
  let (ok, rows) = h.read("trends?range=24h", 60UL)
  assert_eq(ok, 200)
  assert_true(rows.contains("peak_total"))
  assert_true(h.read("services?service_port=80", 60UL).1.contains(":80"))
  assert_eq(
    h.read("services?service_port=81", 60UL).1,
    "{\"end\":\"60\",\"rows\":[]}",
  )
  assert_eq(h.read("flows?window=10", 310UL).0, 400)
  assert_eq(h.read("flows?limit=501", 60UL).0, 400)
  assert_eq(
    h.read("flows?service_port=5433", 60UL).1,
    "{\"end\":\"60\",\"rows\":[]}",
  )
  @async.with_task_group(fn(g) {
    for _ in 0..<5 {
      g.spawn_bg(async fn() { assert_eq(h.read("hosts", 60UL).0, 200) })
    }
  })
  assert_eq(
    execute(1, command("SELECT observed FROM trend_1m WHERE kind='global'")),
    "1",
  )
  ignore(execute(0, command(maintenance(90UL, 0UL, true))))
  assert_eq(execute(1, command("SELECT count(*) FROM retained_flow")), "0")
  assert_eq(
    execute(1, command("SELECT quality & 16 FROM window_1s WHERE ts=10")),
    "16",
  )
  assert_eq(
    execute(1, command("SELECT peak_total FROM trend_1m WHERE kind='global'")),
    "147",
  )
  assert_eq(
    execute(1, command("SELECT count(*) FROM trend_1m WHERE kind='global'")),
    "1",
  )
  for pressure in [true, false] {
    h.pressure = pressure
    assert_eq(h.read("flows?window=10", 90UL), (410, "{\"error\":\"expired\"}"))
    assert_eq(
      h.read("conflicts?start=10&end=50&offset=1", 90UL),
      (410, "{\"error\":\"partial\"}"),
    )
    assert_eq(
      h.read("flows?window=50", 90UL),
      (200, "{\"end\":\"50\",\"rows\":[]}"),
    )
  }
  ignore(
    execute(
      0,
      command(
        "INSERT INTO metric_1s VALUES (51,'host','A','',0,0,100,0,0,0),(52,'host','A','',0,0,1,0,0,0),(52,'host','B','',0,0,5,0,0,0),(51,'host','C','',0,0,200,0,0,0)",
      ),
    ),
  )
  let rank = "hosts?start=51&end=52&sort=active&limit=1&offset="
  for i, key in ["B", "A", "C"] {
    let (code, data) = h.read(rank + i.to_string(), 60UL)
    assert_eq(code, 200)
    assert_true(data.contains("\"entity\":\"\{key}\""))
  }
  h.maintain(":memory:", 310UL)
  assert_eq(execute(1, command("SELECT count(*) FROM retained_flow")), "0")
  h.maintain(":memory:", 1860UL)
  assert_eq(execute(1, command("SELECT count(*) FROM relationship_1s")), "0")
  h.maintain(":memory:", 86700UL)
  assert_eq(execute(1, command("SELECT count(*) FROM trend_1m")), "0")
}

///|
async fn check_upgrade() -> Unit {
  defer close_db()
  let h = history()
  h.connect(":memory:")
  ignore(
    execute(
      0,
      command(
        "DROP VIEW retained_flow; DROP TABLE flow_tick; DROP TABLE socket_origin; INSERT INTO flow_1s VALUES(9,0,0,'a',1,2,3,'b',4,5,6,123,24,1,1,0); UPDATE meta SET cutoff=9",
      ),
    ),
  )
  ignore(execute(0, command(schema)))
  let (a, b) = fixture()
  let flows = []
  let f = merge(10UL, { "a": a, "b": b }, flows~)
  let original = flows[0]
  let other = { ..original, a: { ..original.a, port: 10101, }, }
  h.persist(10UL, h.encode(f, [original, other]))
  h.persist(
    11UL,
    h.encode({ ..f, window: 11UL, }, [
      other,
      { ..original, closed: true, reset: true, },
    ]),
  )
  assert_eq(execute(1, command("SELECT count(*) FROM socket_origin")), "2")
  assert_eq(execute(1, command("SELECT count(*) FROM retained_flow")), "5")
  assert_eq(
    execute(1, command("SELECT slot FROM flow_tick WHERE ts=11 AND fid=0")),
    "1",
  )
  assert_eq(
    execute(
      1,
      command("SELECT closed+rst FROM retained_flow WHERE ts=11 AND fid=1"),
    ),
    "2",
  )
  h.persist(12UL, h.encode({ ..f, window: 12UL, }, [original]))
  assert_eq(
    execute(1, command("SELECT origin FROM flow_tick WHERE ts=12")),
    "12",
  )
  ignore(execute(0, command(maintenance(70UL, 0UL, true))))
  assert_eq(execute(1, command("SELECT count(*) FROM retained_flow")), "3")
}

///|
async fn check_gap() -> Unit {
  defer close_db()
  let h = history()
  h.connect(":memory:")
  let store = Store::new(9UL)
  let (a, b) = fixture()
  for t in 10..<22 {
    let w = t.to_uint64()
    assert_eq(store.add({ ..a, window: w, }, w * 1000UL + 1UL), 200)
    if t == 10 || t == 21 {
      assert_eq(store.add({ ..b, window: w, }, w * 1000UL + 2UL), 200)
    }
    let frame = store.settle(w, sink=h)
    let live : @wire.Summary = @json.from_json(@json.parse(store.summary))
    assert_eq(live.unique, 147UL)
    if t > 10 && t < 21 {
      assert_eq(frame.singles, 1)
      assert_eq(live.relations[0].proc_b, "")
      assert_eq(live.relations[0].quality & 13, 13)
    }
    let (ts, data) = h.queue[0]
    h.queue.clear()
    h.persist(ts, data)
  }
  let (code, body) = h.read("flows?start=11&end=20&quality=single", 21UL)
  assert_eq(code, 200)
  let result : Map[String, Json] = @json.from_json(@json.parse(body))
  let rows : Array[Map[String, Json]] = @json.from_json(result["rows"])
  assert_eq(rows.length(), 10)
  for row in rows {
    assert_eq(row["proc_b"], "")
    assert_eq(row["ab"], "123")
    assert_eq(row["ba"], "24")
  }
  assert_true(h.read("health?window=20", 21UL).1.contains("offline"))
  assert_true(h.read("health?window=21", 21UL).1.contains("recovered"))
}

///|
async fn check_holder_and_cutoff() -> Unit {
  let h = history()
  defer close_db()
  h.connect(":memory:")
  let (a, b) = fixture()
  let flows = []
  let f = merge(10UL, { "a": a, "b": b }, flows~)
  let v = flows[0]
  for i in 0..<3 {
    let w = 10UL + i.to_uint64()
    let owner : @wire.Owner? = if i == 2 {
      None
    } else {
      Some({ name: "app", pid: i + 1, start: 3UL, })
    }
    let flow = { ..v, a: { ..v.a, instance: 8UL, owner, }, closed: i == 2, }
    h.persist(w, h.encode({ ..f, window: w, }, [flow]))
  }
  assert_eq(
    execute(
      1,
      command(
        "SELECT sum(opened)*10+sum(closed) FROM metric_1s WHERE kind='global'",
      ),
    ),
    "1",
  )
  h.committed = 121UL
  h.rolled = 60UL
  assert_eq(h.read("inventory?step=60s&end=120", 121UL).0, 400)
  assert_true(h.read("series?step=60s", 121UL).1.contains("\"end\":\"60\""))
  ignore(execute(0, command("UPDATE meta SET cutoff=310")))
  h.committed = 309UL
  assert_eq(h.read("flows?window=10", 309UL).0, 410)
  assert_eq(h.read("flows?start=10&end=12", 309UL).0, 410)
  for suffix in ["", "&offset=1"] {
    assert_eq(
      h.read("flows?end=309&range=5m" + suffix, 310UL),
      (410, "{\"error\":\"partial\"}"),
    )
  }
  let (status, page) = h.read("flows", 309UL)
  assert_eq(status, 200)
  assert_true(page.contains("\"ts\":11") && !page.contains("\"ts\":10"))
}
