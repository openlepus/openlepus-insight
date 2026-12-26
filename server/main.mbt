///|
async fn answer(
  c : @http.ServerConnection,
  code : Int32,
  kind : String,
  data : &@io.Data,
) -> Unit {
  c.send_response(code, if code == 200 { "OK" } else { "Rejected" }, extra_headers={
    "Content-Type": kind,
    "Cache-Control": "no-store",
  })
  c.write(data)
  c.end_response()
}

///|
async fn receive(
  c : @http.ServerConnection,
  compact : Bool,
) -> (@wire.Batch, Int32) {
  let buf = Buffer()
  while c.read_some(max_len=65536) is Some(s) {
    if buf.length() + s.length() > 4194304 {
      fail("large body")
    }
    buf.write_bytesview(s)
  }
  let bytes = buf.to_bytes()
  let batch : @wire.Batch = if compact {
    @wire.unpack(bytes)
  } else {
    @json.from_json(@json.parse(@utf8.decode(bytes)))
  }
  (batch, buf.length())
}

///|
async fn run() -> Unit {
  guard @env.args() is [_, ingest, ui] else {
    fail("usage: openlepus-insight-server INGEST_ADDR UI_ADDR")
  }
  guard @env.get_env_var("OPENLEPUS_INSIGHT_TOKEN") is Some(token) &&
    token.length() >= 16 else {
    fail("set OPENLEPUS_INSIGHT_TOKEN (16+ chars)")
  }
  let html =
    #|<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    #|<title>OpenLepus Insight · TCP 实时观测</title><link rel="stylesheet" href="/style.css"><body id="app"><script type="module" src="/bridge.js"></script></body></html>
  let js = @fs.read_file("bridge.js").text()
  let css = @fs.read_file("style.css").text()
  let wasm = @fs.read_file("web.wasm").binary()
  let input = @socket.TcpServer(@socket.Addr::parse(ingest), reuse_addr=true)
  defer input.close()
  let view = @http.Server(@socket.Addr::parse(ui), reuse_addr=true)
  defer view.close()
  let h = history()
  let path = @env.get_env_var("OPENLEPUS_INSIGHT_DB").unwrap_or(
    "insight.duckdb",
  )
  defer close_db()
  let store = Store::new((@env.now() - 650UL) / 1000UL)
  println("ingest \{ingest} UI http://\{ui}")
  @async.with_task_group(async fn(group) {
    group.spawn_bg(async fn() { h.writer(path) })
    group.spawn_bg(async fn() {
      input.run_forever(
        async fn(conn, peer) {
          let c = @http.ServerConnection::new(conn)
          defer c.close()
          let endpoint = peer.to_string()
          let address = if endpoint.rev_find(":") is Some(i) {
            endpoint[:i].to_owned()
          } else {
            endpoint
          }
          while true {
            let req = @async.with_timeout(5000, async fn() { c.read_request() })
            let code = if req.meth != Post || req.path != "/report" {
              404
            } else if req.headers.get("Authorization") !=
              Some("Bearer " + token) {
              401
            } else {
              try {
                let (b, bytes) = @async.with_timeout(1500, async fn() {
                  receive(
                    c,
                    req.headers.get("Content-Type") == Some(@wire.COMPACT),
                  )
                })
                store.add(b, @env.now(), bytes~, address~)
              } catch {
                _ => 400
              }
            }
            answer(c, code, "text/plain", "\{code}")
            if code != 200 {
              break
            }
          }
        },
        allow_failure=true,
        max_connections=160,
      )
    })
    group.spawn_bg(async fn() {
      while true {
        let w = (@env.now() - 650UL) / 1000UL
        if w > store.closed_window {
          let frame = store.settle(w, sink=h)
          store.data = @json.to_json(frame).stringify()
        }
        @async.sleep(15)
      }
    })
    view.run_forever(
      async fn(req, _, c) {
        match (req.meth, req.path) {
          (Get, "/") => answer(c, 200, "text/html; charset=utf-8", html)
          (Get, "/bridge.js") =>
            answer(c, 200, "text/javascript; charset=utf-8", js)
          (Get, "/style.css") => answer(c, 200, "text/css; charset=utf-8", css)
          (Get, "/web.wasm") => answer(c, 200, "application/wasm", wasm)
          (Get, path) if path.has_prefix("/api/history/") => {
            let (code, body) = h.read(path[13:].to_owned(), store.closed_window)
            answer(c, code, "application/json", body)
          }
          (Get, "/snapshot") =>
            answer(
              c,
              200,
              "application/json",
              if store.data == "" {
                "null"
              } else {
                store.data
              },
            )
          (Get, stream) if stream == "/events" || stream == "/events/summary" => {
            c.send_response(200, "OK", extra_headers={
              "Content-Type": "text/event-stream",
              "Cache-Control": "no-cache",
              "X-Accel-Buffering": "no",
            })
            c.write("retry: 1000\n\n")
            c.flush()
            let mut last = 0UL
            while true {
              if last != store.closed_window && store.data != "" {
                last = store.closed_window
                let payload = if stream == "/events" {
                  store.data
                } else {
                  store.summary
                }
                let event = "id: \{last}\ndata: \{payload}\n\n"
                @async.with_timeout(2000, async fn() {
                  c.write(event)
                  c.flush()
                })
              }
              @async.sleep(25)
            }
          }
          _ => answer(c, 404, "text/plain", "404")
        }
      },
      allow_failure=true,
      max_connections=64,
    )
  })
}

///|
async fn main {
  run() catch {
    e => {
      println("server \{e}")
      @env.exit(1)
    }
  }
}
