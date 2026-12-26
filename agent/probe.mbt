///|
extern "C" fn probe_open() -> Int32 = "insight_open"

///|
extern "C" fn probe_skeleton() -> @libbpf.Skeleton = "insight_skel"

///|
#borrow(events)
extern "C" fn probe_start(events : @libbpf.Ring) -> Int32 = "insight_start"

///|
extern "C" fn join_reader() -> Unit = "insight_join"

///|
extern "C" fn destroy_probe() -> Unit = "insight_destroy"

///|
extern "C" fn event_map() -> @libbpf.BpfMap = "insight_events"

///|
extern "C" fn callback() -> FuncRef[
  (@libbpf.Data, @libbpf.Data, UInt64) -> Int32,
] = "insight_callback"

///|
let subscription : Ref[@libbpf.Ring?] = Ref(None)

///|
fn probe_stop() -> Unit {
  if subscription.val is Some(ring) {
    join_reader()
    @libbpf.free(ring)
    subscription.val = None
  }
  destroy_probe()
}

///|
extern "C" fn probe_lost() -> UInt64 = "insight_lost"

///|
extern "C" fn probe_failed() -> UInt64 = "insight_failed"

///|
extern "C" fn probe_error() -> Int32 = "insight_error"

///|
extern "C" fn mono_ns() -> UInt64 = "mono_ns"

///|
extern "C" fn pop_sample(a0 : UInt64) -> Int32 = "insight_next"

///|
extern "C" fn sample_text(a0 : Int32) -> Bytes = "event_text"

///|
extern "C" fn event_cookie() -> UInt64 = "event_cookie"

///|
extern "C" fn event_acked() -> UInt64 = "event_acked"

///|
extern "C" fn event_received() -> UInt64 = "event_received"

///|
extern "C" fn event_birth() -> UInt64 = "event_birth"

///|
extern "C" fn event_end() -> UInt64 = "event_end"

///|
extern "C" fn event_at() -> UInt64 = "event_at"

///|
extern "C" fn event_pid() -> UInt64 = "event_pid"

///|
extern "C" fn event_start_ns() -> UInt64 = "event_start_ns"

///|
extern "C" fn event_port() -> UInt64 = "event_port"

///|
extern "C" fn event_peer() -> UInt64 = "event_peer"

///|
extern "C" fn event_terminal() -> UInt64 = "event_terminal"

///|
extern "C" fn event_active() -> UInt64 = "event_active"

///|
extern "C" fn event_tx_fin() -> UInt64 = "event_tx_fin"

///|
extern "C" fn event_rx_fin() -> UInt64 = "event_rx_fin"

///|
extern "C" fn event_reset() -> UInt64 = "event_reset"

///|
fn start_probe() -> String {
  let rc = probe_open()
  if rc != 0 {
    return "BTF/netns/open rc=\{rc}"
  }
  let skel = probe_skeleton()
  let loaded = @libbpf.load(skel)
  if loaded != 0 {
    probe_stop()
    return "map/verifier/load rc=\{loaded}"
  }
  let ring = @libbpf.subscribe(event_map(), callback())
  let err = @libbpf.ring_error(ring)
  if err != 0L {
    destroy_probe()
    return "ring rc=\{err}"
  }
  subscription.val = Some(ring)
  let reader = probe_start(ring)
  if reader != 0 {
    probe_stop()
    return "ring reader rc=\{reader}"
  }
  let attached = @libbpf.attach(skel)
  if attached != 0 {
    probe_stop()
    return "attach rc=\{attached}"
  }
  ""
}

///|
fn drain(peer : String, cutoff : UInt64) -> Array[Event] {
  let events = []
  while pop_sample(cutoff) != 0 {
    let remote = canonical(@utf8.decode_lossy(sample_text(1)))
    if peer != "*" && remote != peer {
      continue
    }
    let local_addr = canonical(@utf8.decode_lossy(sample_text(0)))
    let actor : @wire.Owner? = if event_pid() > 0UL && event_start_ns() > 0UL {
      Some({
        pid: event_pid().to_int(),
        start: event_start_ns() / 10000000UL,
        name: @utf8.decode_lossy(sample_text(2)),
      })
    } else {
      None
    }
    events.push({
      src: "[\{local_addr}]:\{event_port()}",
      dst: "[\{remote}]:\{event_peer()}",
      cookie: event_cookie(),
      birth: event_birth(),
      ended: event_end(),
      at: event_at(),
      terminal: event_terminal() != 0UL,
      active: event_active() != 0UL,
      actor,
      reset: event_reset() != 0UL,
      tx: event_acked(),
      rx: event_received(),
      tx_fin: event_tx_fin(),
      rx_fin: event_rx_fin(),
    })
  }
  events
}
