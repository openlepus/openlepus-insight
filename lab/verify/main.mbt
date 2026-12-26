///|
extern "C" fn split() -> Int32 = "split_agents"

///|
extern "C" fn isolate() -> Int32 = "isolate"

///|
extern "C" fn link_peer(peer : Int32) -> Int32 = "link_peer"

///|
extern "C" fn config(side : Int32) -> Int32 = "config_net"

///|
extern "C" fn loopback() -> Int32 = "loopback_up"

///|
extern "C" fn syncpoint() -> Unit = "syncpoint"

///|
extern "C" fn launch(side : Int32) -> Int32 = "launch_app"

///|
extern "C" fn event() -> Int32 = "app_event"

///|
extern "C" fn signal_app(c : Int32) -> Int32 = "signal_app"

///|
extern "C" fn wait_until(ms : UInt64) -> Unit = "wait_until"

///|
extern "C" fn reap(pid : Int32) -> Int32 = "reap_child"

///|
extern "C" fn kill(pid : Int32, signal : Int32) -> Int32 = "kill"

///|
#borrow(key, value)
extern "C" fn setenv(key : Bytes, value : Bytes, overwrite : Int32) -> Int32 = "fixture_env"

///|
#borrow(cmd, a, b, c)
extern "C" fn run(cmd : Bytes, a : Bytes, b : Bytes, c : Bytes) -> Int32 = "launch_cmd"

///|
fn stop(pid : Int32) -> Unit {
  guard pid > 0 else { abort("invalid child") }
  ignore(kill(pid, 15))
  ignore(reap(pid))
}

///|
fn check(rc : Int32) -> Unit {
  guard rc == 0 else { abort("fixture failure \{rc}") }
}

///|
fn main {
  check(setenv(b"OPENLEPUS_INSIGHT_TOKEN\x00", b"isolated-demo-only\x00", 1))
  check(setenv(b"OPENLEPUS_INSIGHT_DB\x00", b":memory:\x00", 1))
  let peer = split()
  guard peer >= 0 else { abort("fork") }
  let side = if peer == 0 { 1 } else { 0 }
  check(isolate())
  syncpoint()
  if peer > 0 {
    check(link_peer(peer))
  }
  syncpoint()
  check(config(side))
  check(loopback())
  syncpoint()
  let services = if peer > 0 {
    let server = run(
      b"./openlepus-insight-server\x00", b"192.0.2.1:19401\x00", b"127.0.0.1:19402\x00",
      b"\x00",
    )
    wait_until(@env.now() + 300UL)
    let stream = run(
      b"curl\x00", b"-NsS\x00", b"http://127.0.0.1:19402/events\x00", b"\x00",
    )
    Some((server, stream))
  } else {
    None
  }
  syncpoint()
  let (format, name, address) = if peer == 0 {
    (b"json\x00", b"B\x00", b"192.0.2.1\x00")
  } else {
    (b"compact\x00", b"A\x00", b"192.0.2.2\x00")
  }
  check(setenv(b"OPENLEPUS_INSIGHT_FORMAT\x00", format, 1))
  let agent = run(
    b"./openlepus-insight-agent\x00", name, b"http://192.0.2.1:19401\x00", address,
  )
  if peer > 0 {
    syncpoint()
  }
  let worker = launch(side)
  guard worker > 0 else { abort("launch") }
  if peer == 0 {
    guard event() == b'L'.to_int() else { abort("listen") }
    syncpoint()
  }
  guard event() == b'R'.to_int() else { abort("ready") }
  syncpoint()
  let first = @env.now() / 1000UL * 1000UL + 2250UL
  for i in 0..<12 {
    wait_until(first + i.to_uint64() * 1000UL)
    syncpoint()
    check(signal_app(b'T'.to_int()))
    guard event() == b'D'.to_int() else { abort("exchange") }
  }
  wait_until(@env.now() + 2000UL)
  syncpoint()
  stop(agent)
  check(signal_app(b'Q'.to_int()))
  check(reap(worker))
  if services is Some((server, stream)) {
    check(reap(peer))
    wait_until(@env.now() + 2000UL)
    stop(stream)
    stop(server)
  }
}
