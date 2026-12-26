///|
async fn disk_bytes(path : String) -> Int64 {
  @fs.file_size(path) catch {
    _ => 0L
  }
}

///|
/// Seconds are labeled by their end. The minute ending at 120 covers 61..120.
/// Commit the rollup watermark with its rows, before any source expiration.
fn maintenance(w : UInt64, prior : UInt64, pressure : Bool) -> String {
  let minute = w / 60UL * 60UL
  let mut sql = "BEGIN;"
  if prior / 60UL != minute / 60UL || prior == 0UL {
    sql += (
      $|INSERT INTO trend_1m
      $|SELECT ((ts-1)//60+1)*60 AS bucket,kind,entity,peer,
      $|sum(tx),sum(rx),max(tx),max(rx),max(tx::UHUGEINT+rx),
      $|arg_max(ts,tx::UHUGEINT+rx ORDER BY ts),max(active),avg(active),
      $|sum(opened),sum(closed),count(*),bit_or(quality)
      $|FROM metric_1s WHERE ts>(SELECT through_ts FROM rollup) AND ts<=\{minute}
      $|GROUP BY bucket,kind,entity,peer;
      $|UPDATE rollup SET through_ts=\{minute};
    )
    for table in ["window_1s", "metric_1s", "agent_1s", "relationship_1s"] {
      sql += "DELETE FROM \{table} WHERE ts<=\{w}::BIGINT-1800;"
    }
  }
  if prior / 300UL != w / 300UL || prior == 0UL {
    sql += "DELETE FROM trend_1m WHERE ts<=\{minute}::BIGINT-86400;"
  }
  if prior / 30UL != w / 30UL || prior == 0UL || pressure {
    let seconds = if pressure { 60 } else { 300 }
    if pressure {
      sql += "UPDATE window_1s SET quality=quality|16 WHERE ts<=\{w}::BIGINT-60 AND ts>\{w}::BIGINT-300;"
    }
    sql += "DELETE FROM flow_1s WHERE ts<=\{w}::BIGINT-\{seconds};"
    sql += "DELETE FROM flow_tick WHERE ts<=\{w}::BIGINT-\{seconds};"
    // A reference is at most 59 seconds older than its last dependent tick.
    sql += "DELETE FROM socket_origin WHERE origin<=\{w}::BIGINT-\{seconds}-59;"
    sql += "DELETE FROM conflict_1s WHERE ts<=\{w}::BIGINT-\{seconds};"
  }
  sql + "COMMIT"
}

///|
async fn History::maintain(self : History, path : String, w : UInt64) -> Unit {
  let prior = self.cleaned
  if w / 30UL != prior / 30UL || prior == 0UL {
    self.bytes = disk_bytes(path) + disk_bytes(path + ".wal")
    let rss = rss_mib()
    self.pressure = rss >= 460 || self.bytes >= 1879048192L
    ignore(execute(0, command(maintenance(w, prior, self.pressure))))
    self.rolled = w / 60UL * 60UL
    if self.pressure {
      println(
        "history detail pressure at \{w}, RSS \{rss} MiB, database + WAL \{self.bytes} bytes",
      )
    }
    if w / 300UL != prior / 300UL {
      ignore(execute(0, command("CHECKPOINT")))
    }
  }
  self.cleaned = w
}

///|
async fn rss_mib() -> Int32 {
  let status = @fs.read_file("/proc/self/status").text() catch { _ => return 0 }
  for line in status.split("\n") {
    if line.has_prefix("VmRSS:") {
      let kib = line[6:].trim().split(" ").next().unwrap_or("")
      return (@string.parse_int(kib) catch { _ => 0 }) / 1024
    }
  }
  0
}
