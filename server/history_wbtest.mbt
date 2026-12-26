///|
async test "durable windows do not double charge replay or lose historical service evidence" {
  if @env.get_env_var("INSIGHT_LAB_DIR") is Some(dir) {
    measure(dir)
  }
  check_driver()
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
  let data = h.encode(f, flows)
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
  h.maintain(":memory:", 60UL)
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
