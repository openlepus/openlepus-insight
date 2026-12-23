///|
extern "C" fn clock(cpu : Int32) -> Int64 = "lab_clock"

///|
extern "C" fn peak() -> Int64 = "lab_peak"

///|
extern "C" fn writes() -> Int64 = "lab_writes"

///|
/// One sealed second, with implicit contiguous IDs inside each sorted chunk.
pub(all) struct Block {
  ts : Int32
  off : Int32
  ids : FixedArray[Int32]
  key : FixedArray[Int32]
  tx : FixedArray[Int64]
  rx : FixedArray[Int64]
  active : FixedArray[Int32]
  closed : FixedArray[Int32]
}

///|
pub(all) struct Store {
  start : () -> Unit
  append : (Bool, Block) -> Unit
  finish : (Int32, Int32) -> Unit
  read : (Int32, Int32) -> Array[Int64]
  close : () -> Unit
}

///|
fn generate(
  ts : Int32,
  size : Int32,
  detail : Bool,
  consume : (Bool, Block) -> Unit,
) -> Unit {
  for off = 0; off < size; off = off + 2048 {
    let n = (size - off).min(2048)
    let ids = FixedArray::make(n, 0)
    let key = FixedArray::make(n, 0)
    let tx = FixedArray::make(n, 0L)
    let rx = FixedArray::make(n, 0L)
    let active = FixedArray::make(if detail { 0 } else { n }, 0)
    let closed = FixedArray::make(if detail { 0 } else { n }, 0)
    for i in 0..<n {
      let id = off + i
      ids[i] = id
      key[i] = if detail { (ts + id) % 4 } else { id % 20 }
      let v = ((id * 101 + ts * 7919) % 65521).to_int64()
      tx[i] = v + (if ts == 1200 && id == 7 { 5000000000L } else { 1L })
      rx[i] = v * 3L + 127L
      if !detail {
        active[i] = id % 7 + 1
        closed[i] = (id + ts) % 5
      }
    }
    consume(detail, { ts, off, ids, key, tx, rx, active, closed, })
  }
}

///|
pub fn query(k : Int32, end : Int32) -> String {
  match k {
    0 => "SELECT ts,tx,rx FROM rel WHERE id=7 ORDER BY ts"
    1 =>
      "SELECT id,CAST(sum(tx) AS BIGINT),CAST(sum(rx) AS BIGINT) FROM rel WHERE tag=7 GROUP BY id ORDER BY id"
    2 =>
      "SELECT id,CAST(sum(tx+rx) AS BIGINT) AS total FROM rel GROUP BY id ORDER BY total DESC,id LIMIT 10"
    3 =>
      "SELECT id,tag,tx,rx FROM flow WHERE ts=\{end-180} ORDER BY id LIMIT 100"
    _ =>
      "SELECT count(*),min(ts),max(ts) FROM rel UNION ALL SELECT count(*),coalesce(min(ts),2147483647),coalesce(max(ts),0) FROM flow ORDER BY 2"
  }
}

///|
fn percentile(samples : Array[Int64], pct : Int32) -> Int64 {
  samples.sort()
  samples[(samples.length() * pct + 99) / 100 - 1]
}

///|
pub fn run(
  engine : String,
  open : (String, Bool, Int32) -> Store,
) -> Unit raise {
  guard @env.args() is [_, path, c, r, w, n, h] else {
    fail("path flows relations rolling_samples reads history_slots")
  }
  let flows = @string.parse_int(c[:])
  let rels = @string.parse_int(r[:])
  let rolls = @string.parse_int(w[:])
  let repeats = @string.parse_int(n[:])
  let horizon = @string.parse_int(h[:])
  guard flows >= 0 && rels >= 8 && rolls > 0 && repeats > 0 && horizon >= 300 else {
    fail("invalid shape")
  }
  let end = horizon + rolls - 1
  let io = writes()
  let start = clock(0)
  let cpu = clock(1)
  let db = open(path, true, horizon)
  let mut rolling_io = 0L
  let elapsed = []
  for t in 0..<(end + 1) {
    if t == horizon {
      rolling_io = writes()
    }
    let before = clock(0)
    (db.start)()
    generate(t, rels, false, db.append)
    if t >= horizon - 300 {
      generate(t, flows, true, db.append)
    }
    (db.finish)(t, horizon)
    if t >= horizon {
      elapsed.push(clock(0) - before)
    }
  }
  println(
    "load \{engine} flows=\{flows} relations=\{rels} slots=\{horizon} rolls=\{rolls} wall_us=\{clock(0)-start} cpu_us=\{clock(1)-cpu} peak_kib=\{peak()} roll_p50_us=\{percentile(elapsed,50)} roll_p95_us=\{percentile(elapsed,95)} roll_writes=\{writes()-rolling_io}",
  )
  let answers = []
  for k in 0..<5 {
    if k == 3 && flows == 0 {
      continue
    }
    let answer = (db.read)(k, end)
    if k == 4 {
      guard answer[:3].to_owned() ==
        [(horizon * rels).to_int64(), rolls.to_int64(), end.to_int64()] else {
        fail("aggregate retention")
      }
      if flows > 0 &&
        answer[3:].to_owned() !=
        [(flows * 300).to_int64(), (end - 299).to_int64(), end.to_int64()] {
        fail("detail retention")
      }
    }
    if k == 0 && horizon >= 1800 && rolls <= 1200 {
      guard answer[(1200 - rolls) * 3 + 1] >= 5000000000L else {
        fail("peak truncated")
      }
    }
    answers.push((k, answer))
    let timings = []
    for _ in 0..<repeats {
      let tick = clock(0)
      let result = (db.read)(k, end)
      timings.push(clock(0) - tick)
      if answer != result {
        fail("unstable query")
      }
    }
    let mut digest = 0UL
    for v in answer {
      digest = digest * 131UL + v.reinterpret_as_uint64()
    }
    println(
      "query \{k} n=\{answer.length()} digest=\{digest} p50_us=\{percentile(timings,50)} p95_us=\{percentile(timings,95)}",
    )
  }
  (db.close)()
  let stopped = clock(0)
  let again = open(path, false, horizon)
  for pair in answers {
    let result = (again.read)(pair.0, end)
    if engine == "ram" {
      if !result.is_empty() {
        fail("unexpected persistence")
      }
    } else if result != pair.1 {
      fail("reopen mismatch")
    }
  }
  (again.close)()
  println(
    "done \{engine} reopen_all_us=\{clock(0)-stopped} peak_kib=\{peak()} writes=\{writes()-io}",
  )
}
