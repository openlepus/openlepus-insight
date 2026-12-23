///|
#external
priv type Probe

///|
extern "C" fn open_probe(missing_btf : Int32) -> Probe = "probe_open"

///|
#borrow(probe)
extern "C" fn probe_error(probe : Probe) -> Int32 = "probe_error"

///|
#borrow(probe)
extern "C" fn destroy(probe : Probe) -> Unit = "probe_destroy"

///|
#borrow(probe)
extern "C" fn skeleton(probe : Probe) -> @libbpf.Skeleton = "probe_skeleton"

///|
#borrow(probe)
extern "C" fn owners(probe : Probe) -> @libbpf.BpfMap = "owner_map"

///|
#borrow(probe)
extern "C" fn events(probe : Probe) -> @libbpf.BpfMap = "event_map"

///|
#borrow(data)
extern "C" fn collect(data : @libbpf.Data, size : UInt64) -> Int32 = "collect"

///|
#borrow(probe)
extern "C" fn drops(probe : Probe) -> UInt64 = "dropped"

///|
#borrow(probe)
extern "C" fn connections(probe : Probe) -> UInt64 = "established"

///|
extern "C" fn exchange(listener : Int32, with_snapshot : Int32) -> Int32 = "exchange"

///|
extern "C" fn pid() -> Int32 = "getpid"

///|
extern "C" fn count() -> Int32 = "sample_count"

///|
extern "C" fn owner(index : Int32) -> Int32 = "sample_pid"

///|
extern "C" fn port(index : Int32) -> Int32 = "sample_port"

///|
extern "C" fn peer(index : Int32) -> Int32 = "sample_peer"

///|
extern "C" fn tx(index : Int32) -> UInt64 = "sample_tx"

///|
extern "C" fn rx(index : Int32) -> UInt64 = "sample_rx"

///|
extern "C" fn cookie(index : Int32) -> UInt64 = "sample_cookie"

///|
extern "C" fn prior_cookie() -> UInt64 = "prior_cookie"

///|
extern "C" fn prior_rx() -> UInt64 = "prior_rx"

///|
extern "C" fn saturate() -> Unit = "saturate"

///|
extern "C" fn discard(enable : Int32) -> Unit = "discard_samples"

///|
extern "C" fn other_namespace() -> Unit = "other_namespace"

///|
#borrow(probe)
extern "C" fn ring_lost(probe : Probe) -> UInt64 = "ring_lost"

///|
fn exercise(ring : @libbpf.Ring, listener : Int32, snapshot : Bool) -> Int32 {
  let client = exchange(listener, if snapshot { 1 } else { 0 })
  for n = 0; n < 20 && count() < 2; n = n + 1 {
    let rc = @libbpf.poll(ring, 100)
    if rc < 0 {
      return rc
    }
  }
  guard count() == 2 &&
    (
      (port(0) == listener && port(1) != listener) ||
      (port(0) != listener && port(1) == listener)
    ) else {
    return 101
  }
  for i in 0..<2 {
    let server = port(i) == listener
    guard owner(i) == (if server { pid() } else { client }) &&
      port(i) > 0 &&
      port(i) == peer(1 - i) else {
      return 102
    }
    // Only this orderly fixture guarantees SYN and FIN sequence space.
    guard tx(i) == (if server { 2049UL } else { 4098UL }) else { return 103 }
    let previous = if snapshot && server {
      guard cookie(i) == prior_cookie() && prior_rx() == 1024UL else {
        return 104
      }
      prior_rx()
    } else {
      0UL
    }
    let received = rx(i) - 1UL
    guard previous + unaccounted(previous, received) ==
      (if server { 4096UL } else { 2048UL }) &&
      unaccounted(received, received) == 0UL &&
      unaccounted(received, previous) == 0UL else {
      return 105
    }
  }
  0
}

///|
/// Run a fresh skeleton for missing BTF, limited privileges, TCP and map exhaustion.
#export_name("verify")
pub fn verify(scenario : Int32) -> Int32 {
  let probe = open_probe(if scenario == 0 { 1 } else { 0 })
  let opened = probe_error(probe)
  if opened != 0 {
    return 111
  }
  defer destroy(probe)
  let skel = skeleton(probe)
  if scenario == 3 && @libbpf.resize(owners(probe), 1U) != 0 {
    return 106
  }
  if scenario == 4 && @libbpf.resize(events(probe), 65536U) != 0 {
    return 112
  }
  let loaded = @libbpf.load(skel)
  if scenario == 0 {
    return if loaded == -2 { 0 } else { 107 }
  }
  if loaded != 0 {
    return 108
  }
  let attached = @libbpf.attach(skel)
  if scenario == 1 || attached != 0 {
    return attached
  }
  if scenario == 3 {
    ignore(exchange(18082, 0))
    return if drops(probe) >= 1UL { 0 } else { 109 }
  }
  let ring = @libbpf.subscribe(events(probe), (_, data, size) => {
    collect(data, size)
  })
  let err = @libbpf.ring_error(ring)
  if err != 0L {
    return err.to_int()
  }
  defer @libbpf.free(ring)
  if scenario == 4 {
    other_namespace()
    if connections(probe) != 0UL {
      return 113
    }
    discard(1)
    saturate()
    let lost = ring_lost(probe)
    if lost == 0UL || @libbpf.poll(ring, 100) <= 0 {
      return 114
    }
    discard(0)
    let rc = exercise(ring, 18302, false)
    if ring_lost(probe) != lost {
      return 115
    }
    return rc
  }
  let first = exercise(ring, 18080, true)
  if first != 0 {
    return first
  }
  let second = exercise(ring, 18081, false)
  if second != 0 {
    return second
  }
  if connections(probe) == 4UL && drops(probe) == 0UL {
    0
  } else {
    110
  }
}
