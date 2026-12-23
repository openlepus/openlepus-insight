///|
async fn run() -> Unit {
  guard @env.args() is [_, node, url, peer] else {
    fail("usage: openlepus-insight-agent NODE http://HOST:PORT PEER_IP_or_*")
  }
  guard @env.get_env_var("OPENLEPUS_INSIGHT_TOKEN") is Some(token) &&
    token.length() >= 16 else {
    fail("set OPENLEPUS_INSIGHT_TOKEN (16+ chars)")
  }
  let mut prev = []
  let mut last = 0UL
  while true {
    @async.sleep(1000 - (@env.now() % 1000UL).to_int())
    let start = @env.now()
    let w = start / 1000UL
    let rows = scan(peer) catch {
      e => {
        println("scan failed \{e}")
        continue
      }
    }
    if last + 1UL == w {
      let report = batch(node, w, (@env.now() - start).to_int(), prev, rows)
      let data = @json.to_json(report).stringify()
      for i = 0; i < 2; i = i + 1 {
        let code = @async.with_timeout(230, async fn() {
          let (resp, _) = @http.post(url + "/report", data, headers={
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
          })
          resp.code
        }) catch {
          _ => 0
        }
        if code == 200 {
          break
        }
        if i == 1 || code != 0 {
          println("window \{w} failed HTTP \{code}")
          break
        }
        @async.sleep(30)
      }
    }
    prev = rows
    last = w
  }
}

///|
async fn main {
  run() catch {
    e => {
      println("agent \{e}")
      @env.exit(1)
    }
  }
}
