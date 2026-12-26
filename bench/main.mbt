///|
fn make(i : Int32, n : Int32, w : UInt64) -> String {
  let left = i % 2 == 0
  let rows : Array[@wire.Row] = []
  for j = 0; j < n; j = j + 1 {
    let a = "[192.0.2.\{i/2*2+1}]:\{30000+j}"
    let b = "[192.0.2.\{i/2*2+2}]:8080"
    rows.push({
      src: if left {
        a
      } else {
        b
      },
      dst: if left {
        b
      } else {
        a
      },
      life: None,
      cookie: j.to_uint64(),
      owner: Some({
        pid: i + 1,
        start: 1UL,
        name: if left {
          "client"
        } else {
          "service"
        },
      }),
      tx: if left {
        1024UL
      } else {
        256UL
      },
      rx: if left {
        256UL
      } else {
        1024UL
      },
    })
  }
  let batch : @wire.Batch = {
    node: "lab-\{i}",
    window: w,
    scan_ms: 0,
    rows,
    report: None,
    services: None,
    listens: [],
  }
  @json.to_json(batch).stringify()
}

///|
async fn next(stream : @http.Client, w : UInt64) -> @wire.Frame {
  while stream.read_until("\n") is Some(line) {
    if line.has_prefix("data: ") {
      let f : @wire.Frame = @json.from_json(@json.parse(line[6:]))
      if f.window >= w {
        return f
      }
    }
  }
  fail("SSE disconnected")
}

///|
async fn summary(stream : @http.Client, w : UInt64, expected : UInt64) -> Unit {
  while stream.read_until("\n") is Some(line) {
    if line.has_prefix("data: ") {
      let f : @wire.Summary = @json.from_json(@json.parse(line[6:]))
      if f.window < w {
        continue
      }
      guard f.window == w && f.unique == expected else {
        fail("summary mismatch")
      }
      return
    }
  }
  fail("summary disconnected")
}

///|
async fn main {
  let token = @env.get_env_var("OPENLEPUS_INSIGHT_TOKEN").unwrap()
  let (_, stream) = @http.get_stream("http://127.0.0.1:19302/events")
  defer stream.close()
  let viewers = []
  if @env.get_env_var("INSIGHT_SUMMARY_LOAD") == Some("1") {
    for _ in 0..<4 {
      let (_, client) = @http.get_stream(
        "http://127.0.0.1:19302/events/summary",
      )
      viewers.push(client)
    }
  }
  defer (for client in viewers {
    client.close()
  })
  println(
    "nodes,rows_per_node,iteration,body_bytes,post_all_ms,sse_after_boundary_ms,unique_bytes",
  )
  for (count, n) in [(2, 10), (10, 200), (40, 500), (50, 400)] {
    let posts = []
    let events = []
    let receipts = []
    for iter = 0; iter < 14; iter = iter + 1 {
      let w = @env.now() / 1000UL + 1UL
      let bodies = Array::makei(count, fn(i) { make(i, n, w) })
      let mut size = 0
      for s in bodies {
        size += s.length()
      }
      let boundary = w * 1000UL
      if @env.now() < boundary {
        @async.sleep((boundary - @env.now()).to_int().max(0))
      }
      let start = @env.now()
      @async.with_task_group(fn(g) {
        for body in bodies {
          g.spawn_bg(async fn() {
            let (resp, _) = @http.post("http://127.0.0.1:19301/report", body, headers={
              "Authorization": "Bearer " + token,
              "Content-Type": "application/json",
            })
            if resp.code != 200 {
              fail("POST \{resp.code}")
            }
          })
        }
      })
      let cost = (@env.now() - start).to_int()
      if !viewers.is_empty() {
        @async.with_timeout(2500, async fn() {
          @async.with_task_group(fn(g) {
            for client in viewers {
              g.spawn_bg(async fn() {
                summary(client, w, (count * n / 2).to_uint64() * 1280UL)
                if iter >= 2 {
                  receipts.push((@env.now() - boundary).to_int())
                }
              })
            }
          })
        })
      }
      let frame = @async.with_timeout(2500, async fn() { next(stream, w) })
      let latency = (@env.now() - boundary).to_int()
      if frame.window != w ||
        frame.nodes.length() != count ||
        frame.pairs != count * n / 2 ||
        frame.unique != (count * n / 2).to_uint64() * 1280UL ||
        frame.raw != 2UL * frame.unique ||
        frame.skew != 0 {
        fail("bad SSE \{w} \{frame.window} \{frame.pairs}")
      }
      println(
        "\{count},\{n},\{iter},\{size},\{cost},\{latency},\{frame.unique}",
      )
      if iter >= 2 {
        posts.push(cost)
        events.push(latency)
      }
    }
    if !receipts.is_empty() {
      receipts.sort()
      println(
        "# summary nodes=\{count} n=\{receipts.length()} p95_ms=\{receipts[receipts.length()*95/100]}",
      )
    }
    posts.sort()
    events.sort()
    println(
      "# nodes=\{count} posts_median_ms=\{(posts[5]+posts[6]).to_double()/2.0} posts_max_ms=\{posts[11]} sse_median_ms=\{(events[5]+events[6]).to_double()/2.0} sse_max_ms=\{events[11]}",
    )
  }
}
