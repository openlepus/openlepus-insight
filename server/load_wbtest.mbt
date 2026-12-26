///|
/// Run only on disposable paths. Reuse exactly the production batch encoder.
/// A group strips intermediate BEGIN/commit frames so all slots share one commit.
async fn load_case(
  dir : String,
  n : Int32,
  keys : Int32,
  extra : Int32,
  period : Int32,
) -> Unit {
  let path = "\{dir}/n\{n}-k\{keys}-c\{extra}-p\{period}.duckdb"
  guard !@fs.exists(path) else { fail("new directory required") }
  let h = history()
  defer close_db()
  h.connect(path)
  let (a, b) = fixture()
  let flows = []
  let frame = merge(1UL, { "a": a, "b": b }, flows~)
  let base = flows[0]
  let cases = Array::makei(n + extra, i => {
    let o = { ..base.a.owner.unwrap(), pid: i % keys + 1, }
    let left = {
      ..base.a,
      port: 10000 + i,
      cookie: (i + 1).to_uint64(),
      owner: Some(o),
      boot: "sample",
    }
    { ..base, a: left, b: { ..base.b, boot: "sample", }, closed: i >= n, }
  })
  let samples = []
  let mut peak = 0
  let mut body = 0
  let initial = write_volume()
  let rounds = if n >= 50000 {
    5
  } else if n == 10000 && keys == 1000 && extra == 0 && period == 1 {
    1920
  } else {
    30
  }
  let started = @env.now()
  for i = 0; i < rounds; i = i + period {
    let chunk = Buffer()
    ctext(chunk, "BEGIN")
    for j in 1..<(period + 1) {
      let w = (i + j).to_uint64()
      let data = h.encode({ ..frame, window: w, }, cases)
      let suffix = command("UPDATE meta SET cutoff=\{w}; COMMIT")
      chunk.write_bytesview(data[6:data.length() - suffix.length() - 1])
    }
    ctext(chunk, "")
    let end = (i + period).to_uint64()
    ctext(chunk, "UPDATE meta SET cutoff=\{end}; COMMIT")
    let data = chunk.to_bytes()
    body = data.length() / period
    let t = @env.now()
    h.persist(end, data)
    samples.push((@env.now() - t).to_int())
    h.maintain(path, end)
    if end % 300UL == 0UL {
      println("through=\{end} bytes=\{disk_bytes(path)} rss=\{rss_mib()}")
    }
    peak = peak.max(rss_mib())
  }
  let elapsed = @env.now() - started
  let writes = write_volume() - initial
  let t = @env.now()
  let (code, _) = h.read("rankings?range=30m&scope=process", rounds.to_uint64())
  let read = @env.now() - t
  assert_eq(code, 200)
  samples.sort()
  if rounds > 1800 {
    assert_eq(execute(1, command("SELECT count(*) FROM window_1s")), "1800")
    assert_eq(
      execute(1, command("SELECT count(*) FROM trend_1m WHERE kind='global'")),
      "32",
    )
  }
  assert_eq(
    execute(1, command("select count(*) from flow_1s")),
    ((n + extra) * rounds.min(300)).to_string(),
  )
  println(
    "sample n=\{n} keys=\{keys} closures=\{extra} period=\{period} bytes_per_slot=\{body} rss=\{peak} max_ms=\{samples.last().unwrap()} write_p95_ms=\{samples[(samples.length()*95+99)/100-1]} wall_ms=\{elapsed} write_kib=\{writes/1024L} query_ms=\{read} http=\{code}",
  )
}

///|
async fn write_volume() -> Int64 {
  for line in @fs.read_file("/proc/self/io").text().split("\n") {
    if line.has_prefix("write_bytes:") {
      return @string.parse_int64(line[12:].trim())
    }
  }
  fail("missing io")
}

///|
async fn measure(dir : String) -> Unit {
  for period in [1, 5, 10] {
    load_case(dir, 10000, 1000, 0, period)
  }
  load_case(dir, 1000, 100, 0, 1)
  load_case(dir, 10000, 10000, 0, 1)
  load_case(dir, 10000, 1000, 5000, 1)
  load_case(dir, 50000, 10000, 0, 1)
}
