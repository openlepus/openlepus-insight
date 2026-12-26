///|
fn decode_param(raw : StringView) -> String raise {
  let data = @utf8.encode(raw)
  let buf = Buffer()
  for i = 0; i < data.length(); {
    if data[i] == 37 {
      guard i + 2 < data.length() else { fail("escape") }
      let hex = @utf8.decode(data[i + 1:i + 3])
      let v = @string.parse_int(hex[:], radix=16)
      guard v > 0 && v <= 255 else { fail("escape") }
      buf.write_byte(v.to_byte())
      continue i + 3
    }
    buf.write_byte(if data[i] == 43 { 32 } else { data[i] })
    continue i + 1
  }
  @utf8.decode(buf.to_bytes())
}

///|
fn params(path : String) -> (String, Map[String, String]) raise {
  guard path.length() <= 4096 else { fail("length") }
  let args : Map[String, String] = Map([])
  let parts = path.split("?").collect()
  guard parts.length() <= 2 else { fail("query") }
  if parts.length() == 2 {
    for p in parts[1].split("&") {
      guard p.split("=").collect() is [key, v] && !v.is_empty() else {
        fail("parameter")
      }
      let k = key.to_owned()
      guard [
          "range", "end", "window", "step", "scope", "host", "service_port", "process_id",
          "sort", "limit", "offset", "peer", "start", "other", "other_process", "search",
          "proc_a", "proc_b", "svc", "svc_ip", "svc_port", "min_bytes", "quality",
          "direction", "service_ip", "agent",
        ].contains(k) &&
        !args.contains(k) else {
        fail("parameter")
      }
      args[k] = decode_param(v)
    }
  }
  (parts[0].to_owned(), args)
}

///|
fn literal(s : String) -> String {
  "'" + s.replace_all(old="'", new="''") + "'"
}

///|
fn plan(
  path : String,
  now : UInt64,
  committed : UInt64,
  rolled : UInt64,
) -> (UInt64, String) raise {
  let (route, p) = params(path)
  fn arg(k : String, d : String) -> String {
    p.get(k).unwrap_or(d)
  }
  guard ["1s", "60s"].contains(arg("step", "1s")) &&
    !(p.contains("window") && p.contains("end")) else {
    fail("range")
  }
  let series = ["trends", "inventory", "series"].contains(route)
  let minutes = series &&
    (arg("step", "1s") == "60s" || arg("range", "") == "24h")
  let detail = route == "flows" || route == "conflicts"
  let limit = @string.parse_int(arg("limit", "100")[:])
  let offset = @string.parse_int(arg("offset", "0")[:])
  guard limit > 0 &&
    limit <= (if route == "overview" || route == "series" { 1800 } else { 500 }) &&
    offset >= 0 &&
    offset <= 1000000 else {
    fail("page")
  }
  guard offset == 0 || p.contains("window") || p.contains("end") else {
    fail("pin end")
  }
  let span : UInt64 = match
    arg("range", if minutes { "24h" } else if detail { "5m" } else { "1m" }) {
    "1m" => 60UL
    "5m" => 300UL
    "15m" => 900UL
    "30m" => 1800UL
    "24h" if minutes => 86400UL
    _ => fail("range")
  }
  let cap = if minutes { 86400UL } else if detail { 300UL } else { 1800UL }
  let cutoff = if minutes { committed.min(rolled) } else { committed }
  let end = @string.parse_uint64(
    arg("window", arg("end", cutoff.to_string()))[:],
  )
  guard end <= cutoff && end <= now && span <= cap else { fail("time") }
  let aligned = if minutes { end / 60UL * 60UL } else { end }
  let lower = now - now.min(cap)
  let begin = if p.get("start") is Some(t) {
    let first = @string.parse_uint64(t[:])
    guard !p.contains("window") &&
      p.contains("end") &&
      first > lower &&
      first <= aligned &&
      aligned - first < cap else {
      fail("start")
    }
    first - 1UL
  } else if p.contains("window") {
    aligned - aligned.min(if minutes { 60UL } else { 1UL })
  } else {
    aligned - aligned.min(span)
  }
  guard aligned > lower &&
    (detail || !p.contains("offset") || begin >= lower || !p.contains("end")) else {
    fail("expired")
  }
  // The default rolling range can advance its lower bound while queued.
  // Explicit intervals and subsequent pages must keep their original bounds.
  let rolling = detail && !p.contains("end") && !p.contains("window")
  if detail && !rolling && begin < lower {
    return (aligned, "SELECT 'partial'")
  }
  let floor = "(SELECT cutoff::BIGINT-300 FROM meta)"
  let time = "ts>\{begin.max(lower)} AND ts<=\{aligned}" +
    (if rolling { " AND ts>\{floor}" } else { "" })
  let host = p.get("host").map(literal)
  let proc = p.get("process_id").map(literal)
  let mut filters = ""
  if host is Some(h) {
    filters += " AND (host_a=\{h} OR host_b=\{h})"
  }
  if proc is Some(s) {
    filters += " AND (proc_a=\{s} OR proc_b=\{s})"
  }
  if p.get("other") is Some(name) {
    guard host is Some(h) else { fail("pair") }
    let peer = literal(name)
    filters += " AND ((host_a=\{h} AND host_b=\{peer}) OR (host_b=\{h} AND host_a=\{peer}))"
  }
  if p.get("other_process") is Some(name) {
    guard proc is Some(id) else { fail("process pair") }
    let peer = literal(name)
    filters += " AND ((proc_a=\{id} AND proc_b=\{peer}) OR (proc_b=\{id} AND proc_a=\{peer}))"
  }
  if p.get("service_ip") is Some(ip) {
    filters += " AND service_ip=" + literal(ip)
  }
  for
    (k, col) in [
      ("proc_a", "proc_a"),
      ("proc_b", "proc_b"),
      ("svc", "service_host"),
      ("svc_ip", "service_ip"),
    ] {
    if p.get(k) is Some(v) {
      guard v.has_prefix(".") else { fail("dimension") }
      filters += " AND " + col + "=" + literal(v[1:].to_owned())
    }
  }
  if p.get("svc_port") is Some(v) {
    let port = @string.parse_int(v[:])
    guard port >= 0 && port <= 65535 else { fail("port") }
    filters += " AND service_port=\{port}"
  }
  if route == "flows" {
    if p.get("agent") is Some(status) {
      guard [
        "online", "impaired", "delayed", "late", "offline", "recovered", "incomplete",
      ].contains(status) else {
        fail("agent")
      }
      filters += " AND EXISTS (SELECT 1 FROM agent_1s a WHERE a.ts=f.ts AND a.node IN (r.host_a,r.host_b) AND a.health=" +
        literal(status) +
        ")"
    }
    if p.get("search") is Some(q) {
      filters += " AND contains(lower(concat_ws(' ',host_a,host_b,proc_a,proc_b,ip_a,ip_b,port_a,port_b,service_port)),lower(" +
        literal(q) +
        "))"
    }
    if p.get("min_bytes") is Some(raw) {
      let min = @string.parse_uint64(raw[:])
      filters += " AND f.ab::UHUGEINT+f.ba>=\{min}"
    }
    filters += match arg("quality", "all") {
      "single" => " AND (f.quality&1)>0"
      "skew" => " AND (f.quality&2)>0"
      "unknown" => " AND (f.quality&4)>0"
      "closed" => " AND f.closed=1"
      "paired" => " AND (f.quality&1)=0"
      "all" => ""
      _ => fail("quality")
    }
  }
  if p.get("service_port") is Some(v) {
    let port = @string.parse_int(v[:])
    guard port > 0 && port <= 65535 else { fail("port") }
    filters += " AND service_port=\{port}"
    if route == "services" || arg("scope", "") == "service" {
      p["peer_port"] = port.to_string()
    } else if route != "relationships" && route != "flows" {
      fail("service scope")
    }
    if host is Some(h) {
      filters += " AND service_host=\{h}"
    }
  }
  let mut scope = arg("scope", "global")
  let mut cond = ""
  match route {
    "hosts" => scope = "host"
    "processes" => scope = "process"
    "services" => scope = "service"
    "topology" => scope = "link"
    _ => ()
  }
  guard ["global", "host", "process", "service", "link"].contains(scope) else {
    fail("scope")
  }
  if proc is Some(s) {
    scope = "process"
    cond += " AND entity=\{s}"
  }
  if host is Some(h) {
    if scope == "process" {
      cond += " AND json_extract_string(try_cast(entity AS JSON),'$[0]')=\{h}"
    } else if scope == "link" {
      cond += " AND (entity=\{h} OR peer=\{h})"
    } else {
      cond += " AND entity=\{h}"
    }
  }
  if p.get("peer") is Some(v) {
    if scope == "link" && host is Some(h) {
      cond += " AND entity=" + h
    }
    cond += " AND peer=" + literal(v)
  }
  if p.get("peer_port") is Some(v) {
    cond += " AND ends_with(peer,':\{v}')"
  }
  let table = if minutes { "trend_1m" } else { "metric_1s" }
  let source = "FROM \{table} WHERE \{time} AND kind='\{scope}'\{cond}"
  let sort = match arg("sort", "total") {
    "total" => "sum(tx)+sum(rx)"
    "tx" => "sum(tx)"
    "rx" => "sum(rx)"
    "active" => "active"
    _ => fail("sort")
  }
  let flow_order = (match arg("sort", "") {
      "total" => "(f.ab::UHUGEINT+f.ba)"
      "tx" => "f.ab"
      "rx" => "f.ba"
      "active" => "(1-f.closed)"
      _ => "ts"
    }) +
    (if arg("direction", "desc") == "asc" { " ASC" } else { " DESC" })
  let last = if minutes {
    "max(active_max)"
  } else {
    "coalesce(sum(active) FILTER (ts=\{aligned}),0)"
  }
  let sql = match route {
    "inventory" =>
      "SELECT kind,entity,peer,sum(tx::HUGEINT)::VARCHAR AS tx,sum(rx::HUGEINT)::VARCHAR AS rx,\{last} AS active,sum(opened) AS opened,sum(closed) AS closed,bit_or(quality) AS quality FROM \{table} WHERE \{time} AND kind IN ('host','link','process','service') GROUP BY kind,entity,peer ORDER BY kind,entity,peer"
    "series" => {
      let detail_cols = if minutes {
        "peak_total::VARCHAR AS peak,peak_ts,observed,active_max AS active"
      } else {
        "(tx::UHUGEINT+rx)::VARCHAR AS peak,ts AS peak_ts,1 AS observed,active"
      }
      "SELECT ts,sum_tx, sum_rx,peak,peak_ts,observed,active,quality FROM (SELECT ts,tx::VARCHAR AS sum_tx,rx::VARCHAR AS sum_rx,\{detail_cols},quality \{source}) ORDER BY ts"
    }
    "health" =>
      "SELECT node,arg_max(health,ts) AS health,max(ts) AS ts,count(*) AS samples FROM agent_1s WHERE \{time} GROUP BY node ORDER BY node"
    "bounds" =>
      "SELECT min(ts) FILTER (ts>\{now}::BIGINT-1800) AS first_second,min(ts) FILTER (ts>\{now}::BIGINT-300 AND (quality & 16)=0) AS first_detail,(SELECT min(ts) FROM trend_1m WHERE ts>\{now}::BIGINT-86400) AS first_minute FROM window_1s WHERE ts<=\{aligned}"
    "overview" =>
      "SELECT * REPLACE(raw_bytes::VARCHAR AS raw_bytes,unique_bytes::VARCHAR AS unique_bytes) FROM window_1s WHERE \{time} ORDER BY ts"
    "conflicts" =>
      "SELECT ts,node,evidence::JSON AS observation FROM conflict_1s WHERE \{time} ORDER BY ts DESC,ordinal"
    "coverage" => "SELECT * FROM agent_1s WHERE \{time} ORDER BY ts,node"
    "pair_series" =>
      "SELECT ts,sum(ab)::VARCHAR AS sum_tx,sum(ba)::VARCHAR AS sum_rx,1 AS observed,bit_or(quality) AS quality FROM relationship_1s WHERE \{time}\{filters} GROUP BY ts ORDER BY ts"
    "flows" =>
      "SELECT f.* REPLACE(cookie_a::VARCHAR AS cookie_a,cookie_b::VARCHAR AS cookie_b,instance_a::VARCHAR AS instance_a,instance_b::VARCHAR AS instance_b,f.ab::VARCHAR AS ab,f.ba::VARCHAR AS ba),host_a,host_b,proc_a,proc_b,service_host,service_ip,service_port,service_side FROM retained_flow f JOIN relationship_1s r USING(ts,rid) WHERE \{time}\{filters} ORDER BY \{flow_order},ts DESC,fid"
    "relationships" =>
      "SELECT host_a,host_b,proc_a,proc_b,service_host,service_ip,service_port,service_side,sum(ab)::VARCHAR AS ab,sum(ba)::VARCHAR AS ba,coalesce(sum(active) FILTER (ts=\{aligned}),0) AS active,sum(opened) AS opened,sum(closed) AS closed,bit_or(quality) AS quality FROM relationship_1s WHERE \{time}\{filters} GROUP BY ALL ORDER BY sum(ab)+sum(ba) DESC,1,2,3,4,5,6,7,8"
    "trends" => {
      let extra = if minutes {
        ",peak_tx::VARCHAR AS peak_tx,peak_rx::VARCHAR AS peak_rx,peak_total::VARCHAR AS peak_total"
      } else {
        ""
      }
      "SELECT * REPLACE(tx::VARCHAR AS tx,rx::VARCHAR AS rx\{extra}) \{source} ORDER BY ts,entity,peer"
    }
    "rankings" | "hosts" | "processes" | "services" | "topology" =>
      "SELECT entity,peer,sum(tx)::VARCHAR AS tx,sum(rx)::VARCHAR AS rx,\{last} AS active,sum(opened) AS opened,sum(closed) AS closed,bit_or(quality) AS quality \{source} GROUP BY entity,peer ORDER BY \{sort} DESC,entity,peer"
    _ => fail("route")
  }
  let page = "SELECT coalesce(to_json(list(t))::VARCHAR,'[]') FROM (\{sql} LIMIT \{limit} OFFSET \{offset}) t"
  // Read the pressure markers in the same DuckDB snapshot as the page.
  // Never silently return an incomplete ranking or a misleading empty page.
  let query = if detail {
    let crossed = if rolling { "false" } else { "\{begin.max(lower)}<\{floor}" }
    "SELECT CASE WHEN \{aligned}<=\{floor} OR bool_and((quality&16)>0) THEN 'expired' WHEN \{crossed} OR bool_or((quality&16)>0) THEN 'partial' ELSE (\{page}) END FROM window_1s WHERE \{time}"
  } else {
    page
  }
  (aligned, query)
}

///|
async fn History::read(
  self : History,
  path : String,
  now : UInt64,
) -> (Int32, String) {
  if path == "status" {
    let rss = rss_mib()
    let status : Json = {
      "live": @json.to_json(now),
      "rolled": @json.to_json(self.rolled),
      "committed": @json.to_json(self.committed),
      "available": @json.to_json(self.ready),
      "dropped": @json.to_json(self.dropped),
      "queued_bytes": @json.to_json(self.pending),
      "disk_bytes": @json.to_json(self.bytes),
      "rss_mib": @json.to_json(rss),
      "pressure": @json.to_json(self.pressure),
    }
    return (200, status.stringify())
  }
  if !self.ready || self.committed == 0UL {
    return (503, "{}")
  }
  let rss = rss_mib()
  if self.waiting >= 16 || rss >= 460 {
    return (429, "{}")
  }
  if !self.ready {
    return (503, "{}")
  }
  let (end, sql) = plan(path, now, self.committed, self.rolled) catch {
    _ => return (400, "{}")
  }
  self.waiting += 1
  defer {
    self.waiting -= 1
  }
  if self.waiting > 16 {
    return (429, "{}")
  }
  let timeout = if path.has_prefix("rankings") ||
    path.has_prefix("relationships") {
    5000
  } else {
    2000
  }
  let data = @async.with_timeout_opt(timeout, async fn() {
    let n = if self.pressure || rss_mib() >= 435 { 1 } else { 2 }
    while self.ready {
      for lane in 0..<n {
        if !self.readers[lane] {
          self.readers[lane] = true
          defer {
            self.readers[lane] = false
          }
          return execute(lane + 1, command(sql))
        }
      }
      @async.sleep(5)
    }
    fail("history unavailable")
  }) catch {
    _ => return (503, "{}")
  }
  guard data is Some(rows) else { return (504, "{}") }
  if rows == "expired" || rows == "partial" {
    return (410, "{\"error\":\"\{rows}\"}")
  }
  (200, "{\"end\":\"\{end}\",\"rows\":\{rows}}")
}
