///|
/// Synthetic inputs only for the isolated local demo server.
async fn main {
  let token = @env.get_env_var("OPENLEPUS_INSIGHT_TOKEN").unwrap()
  let names = ["api-gw", "svc-01", "svc-02", "store-db", "store-kv"]
  let procs = ["nginx", "orders", "payments", "postgres", "redis"]
  let ports = [443, 8080, 9000, 5432, 6379]
  while true {
    @async.sleep(1000 - (@env.now() % 1000UL).to_int())
    let w = @env.now() / 1000UL
    let rows : Array[Array[@wire.Row]] = Array::makei(5, _ => [])
    for i, (a, b) in [(0, 1), (0, 2), (1, 3), (1, 4), (2, 4), (0, 1)] {
      let src = "[10.1.0.\{a+1}]:\{45110+i}"
      let dst = "[10.1.0.\{b+1}]:\{ports[b]}"
      let tx = ((w + 7UL) * (i + 12).to_uint64() % 23UL + 1UL) * 1234UL
      let rx = (w * 7UL % 13UL + 1UL) * (8 - i).to_uint64() * 8192UL
      for k in [a, b] {
        let client = k == a
        rows[k].push({
          src: if client {
            src
          } else {
            dst
          },
          dst: if client {
            dst
          } else {
            src
          },
          owner: Some({ pid: 100 + k, start: 1UL, name: procs[k], }),
          life: None,
          cookie: i.to_uint64(),
          tx: if client {
            tx
          } else {
            rx
          },
          rx: if client {
            rx
          } else {
            tx
          },
        })
      }
    }
    for k, node in names {
      let report : @wire.Batch = {
        node,
        window: w,
        scan_ms: 31 + k,
        rows: rows[k],
        report: Some({
          version: 2,
          boot: "demo-" + node,
          agent_version: "synthetic-example",
          mode: "native",
          reason: "",
          events: [],
          reconciled: w,
          lost: 0UL,
          failed: 0UL,
          gaps: 0,
          omitted: 0,
          late: 0,
          active: rows[k].length(),
          closed: 0,
          unknown: 0,
          part: 0,
          parts: 1,
          records: rows[k].length(),
        }),
        services: Some([
          {
            protocol: "tcp",
            address: "0.0.0.0",
            port: ports[k],
            owners: [{ pid: 100 + k, start: 1UL, name: procs[k], }],
          },
        ]),
        listens: ["\{node}  [0.0.0.0]:\{ports[k]}  \{procs[k]} #\{100+k}"],
      }
      let (r, _) = @http.post(
        "http://127.0.0.1:19301/report",
        @json.to_json(report).stringify(),
        headers={ "Authorization": "Bearer " + token },
      )
      if r.code != 200 {
        fail("demo HTTP \{r.code}")
      }
    }
  }
}
