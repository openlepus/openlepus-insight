///|
fn policy(value : String, start : () -> String) -> (Bool, String) raise {
  guard value == "native" || value == "auto" || value == "hybrid" else {
    fail("OPENLEPUS_INSIGHT_MODE must be auto, native or hybrid")
  }
  if value == "native" {
    return (false, "")
  }
  let error = start()
  if error != "" && value == "hybrid" {
    fail(error)
  }
  (error == "", error)
}

///|
async fn run() -> Unit {
  guard @env.args() is [_, node, url, peer] else {
    fail("usage: openlepus-insight-agent NODE http://HOST:PORT PEER_IP_or_*")
  }
  guard @env.get_env_var("OPENLEPUS_INSIGHT_TOKEN") is Some(token) &&
    token.length() >= 16 else {
    fail("set OPENLEPUS_INSIGHT_TOKEN (16+ chars)")
  }
  let boot = @utf8.decode_lossy(
      read_record(b"/proc/sys/kernel/random/boot_id\x00"),
    )
    .trim()
    .to_owned()
  guard !boot.is_empty() else { fail("missing Linux boot ID") }
  let profile = @env.get_env_var("OPENLEPUS_INSIGHT_PROFILE") == Some("1")
  let compact = match
    @env.get_env_var("OPENLEPUS_INSIGHT_FORMAT").unwrap_or("compact") {
    "compact" => true
    "json" => false
    _ => fail("expected compact or json for OPENLEPUS_INSIGHT_FORMAT")
  }
  let requested = @env.get_env_var("OPENLEPUS_INSIGHT_MODE").unwrap_or("auto")
  let (enabled, reason) = policy(requested, start_probe)
  let mut hybrid = enabled
  defer (if hybrid { probe_stop() })
  let mut fallback = reason
  println("agent \{node} hybrid=\{hybrid} \{reason}")
  let initial = mono_ns()
  let mut ledger = Ledger::new(initial)
  let mut prev = scan(peer, profile)
  if hybrid {
    let cutoff = mono_ns()
    ignore(
      ledger.reconcile(
        prev,
        drain(peer, cutoff),
        cutoff,
        false,
        scan_start=initial,
      ),
    )
  }
  let mut last = @env.now() / 1000UL
  let mut lost = 0UL
  let mut failed = 0UL
  let mut missed = 0
  while true {
    @async.sleep(1000 - (@env.now() % 1000UL).to_int())
    let start = @env.now()
    let w = start / 1000UL
    if hybrid && probe_error() != 0 {
      fallback = "ring poll rc=\{probe_error()}"
      if requested == "hybrid" {
        fail(fallback)
      }
      probe_stop()
      hybrid = false
      missed += 1
    }
    let scan_start = mono_ns()
    let after = scan(peer, profile) catch {
      e => {
        println("scan failed \{e}")
        missed += 1
        continue
      }
    }
    let cutoff = mono_ns()
    let aligned = last + 1UL == w
    if !aligned {
      missed += 1
      ledger = Ledger::new(cutoff)
      prev = []
    }
    let base = batch(node, w, 0, if hybrid { [] } else { prev }, after)
    let drops = if hybrid { probe_lost() } else { lost }
    let failures = if hybrid { probe_failed() } else { failed }
    let rows = if hybrid {
      let events = drain(peer, cutoff)
      ledger.reconcile(
        after,
        events,
        cutoff,
        drops != lost || failures != failed,
        scan_start~,
      )
    } else {
      base.rows
    }
    let services : Array[@wire.Listener] = []
    let mut active = 0
    for r in after {
      if r.listen {
        services.push({
          protocol: "tcp",
          address: r.local_ip,
          port: r.sport,
          owners: r.owners,
        })
      } else {
        active += 1
      }
    }
    let mut closed = 0
    let mut unknown = 0
    for r in rows {
      if r.life is Some(l) && l.closed {
        closed += 1
      }
      if r.owner is None {
        unknown += 1
      }
    }
    let kept = rows.length().min(65536)
    let limit = services.length().min(1024)
    let meta : @wire.Report = {
      version: 2,
      agent_version: "0.2-dev",
      boot,
      mode: if hybrid {
        "hybrid"
      } else {
        "native"
      },
      reason: fallback,
      events: if hybrid {
        ["connect4", "connect6", "accept", "state", "destroy"]
      } else {
        []
      },
      reconciled: w,
      lost: drops - lost,
      failed: failures - failed,
      gaps: missed + (if hybrid { ledger.gaps } else { 0 }),
      omitted: rows.length() - kept + services.length() - limit,
      late: if hybrid {
        ledger.late
      } else {
        0
      },
      active,
      closed,
      unknown,
      part: 0,
      parts: 1,
      records: kept,
    }
    let b = {
      ..base,
      scan_ms: (@env.now() - start).to_int(),
      report: Some(meta),
      rows: rows[:kept].to_owned(),
      listens: base.listens[:limit].to_owned(),
      services: Some(services[:limit].to_owned()),
    }
    if profile {
      println("profile reconcile_us=\{(mono_ns()-cutoff)/1000UL}")
    }
    prev = after
    last = w
    failed = failures
    lost = drops
    missed = if upload(url, token, b, compact, profile) { 0 } else { 1 }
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
