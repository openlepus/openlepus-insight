///|
async test "durable windows do not double charge replay or lose historical service evidence" {
  check_driver()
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
  assert_eq(execute(1, command("select count(*) from flow_1s")), "1")
  assert_eq(execute(2, command("select cutoff from meta")), "10")
  for i in 11..<23 {
    h.offer({ ..f, window: i.to_uint64(), }, flows)
  }
  assert_eq(h.queue.length(), 10)
  assert_eq(h.dropped, 2UL)
}
