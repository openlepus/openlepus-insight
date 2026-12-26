///|
fn paint(id : String, value : String) -> Unit = "ui" "paint"

///|
fn field(id : String) -> String = "ui" "field"

///|
fn stamp(t : String) -> String = "ui" "stamp"

///|
fn encode(v : String) -> String = "ui" "encode"

///|
fn request(k : String, path : String, pages : Int32) -> Unit = "ui" "request"

///|
fn sync() -> Unit = "ui" "sync"

///|
fn start(
  event : FuncRef[(String, Int32, Int32) -> Unit],
  data : FuncRef[(String, String, Int32) -> Unit],
) -> Unit = "ui" "start"

///|
fn clock(t : Int32) -> String {
  if t <= 0 {
    "--:--:--"
  } else {
    stamp(t.to_string())
  }
}

///|
fn sample(r : Record) -> Sample {
  let global = r.contains("unique_bytes")
  let ts = num(r, "ts")
  let tx = if global { bytes(r, "unique_bytes") } else { bytes(r, "sum_tx") }
  let rx = bytes(r, "sum_rx")
  {
    tx,
    rx,
    raw: bytes(r, "raw_bytes"),
    peak: if global {
      tx
    } else {
      bytes(r, "peak")
    },
    peak_ts: if global {
      ts
    } else {
      num(r, "peak_ts")
    },
    active: num(r, "active"),
    observed: if global {
      if num(r, "reporting") > 0 &&
        (num(r, "conflicts") == 0 || num(r, "paired") + num(r, "singles") > 0) {
        1
      } else {
        0
      }
    } else {
      num(r, "observed")
    },
    flags: num(r, "quality"),
    conflicts: num(r, "conflicts"),
  }
}

///|
fn backfill() -> Unit {
  let end = available_end()
  if end <= 0 || !s.available {
    return
  }
  let path = if old() {
    "series?range=24h&step=60s"
  } else {
    "overview?range=30m"
  }
  s.history_end = end
  request("history", path + "&end=\{end}&limit=1800", 1)
}

///|
fn period() -> String {
  "start=\{first()}&end=\{s.to}" + (if old() { "&step=60s" } else { "" })
}

///|
fn load_selected() -> Unit {
  request("trend", "", 0)
  s.points.clear()
  s.series_error = ""
  guard selected() is Some(v) && s.available else { return }
  let end = available_end().min(s.to)
  s.trend_end = end
  let scope = match v.kind {
    0 => "series?scope=host&host=" + encode(v.a)
    1 => "series?scope=process&process_id=" + encode(v.p)
    2 => "series?scope=link&host=" + encode(v.a) + "&peer=" + encode(v.b)
    _ => "pair_series?" + target(v)
  }
  let span = if old() { "24h&step=60s" } else { "5m" }
  if end > 0 {
    request(
      "trend",
      scope + "&range=\{span}&end=\{end}&limit=\{if old(){1800}else{300}}",
      1,
    )
  }
}

///|
fn load_flows() -> Unit {
  request("flows", "", 0)
  s.flows.clear()
  s.flow_error = ""
  s.flow = -1
  if s.panel != 6 && s.panel != 4 && !(s.panel < 0 && s.rank == 4 && !s.folded) {
    return
  }
  if short() {
    s.flow_error = "明细已过期或保留期缩短"
    return
  }
  if !s.available {
    s.flow_error = "历史存储暂不可用"
    return
  }
  if s.committed < s.to {
    s.flow_error = "等待提交"
    return
  }
  if s.panel == 6 {
    s.flow_error = "正在读取…"
    request(
      "flows",
      "conflicts?" + period() + "&limit=21&offset=\{s.page*20}",
      1,
    )
    return
  }
  let size = if s.panel == 4 { 20 } else { 5 }
  let sort = ["total", "tx", "rx", "active"][s.sort]
  let mut path = "flows?" +
    period() +
    "&limit=\{size+1}&offset=\{s.page*size}&sort=" +
    sort
  if s.asc {
    path += "&direction=asc"
  }
  if s.filter != "" {
    guard s.active.lookup(s.filter) is Some(row) else {
      s.flow_error = "所选对象在此窗口无记录"
      return
    }
    path += "&" + target(row)
  }
  if s.query != "" {
    path += "&search=" + encode(s.query)
  }
  if s.agent_filter != "" {
    path += "&agent=" + encode(s.agent_filter)
  }
  if s.mask != "" {
    path += "&quality=" + s.mask
  }
  if s.min > 0 {
    path += "&min_bytes=\{s.min}"
  }
  s.flow_error = "正在读取…"
  request("flows", path, 1)
}

///|
fn snapshot() -> Unit {
  s.waiting_snapshot = false
  for k in ["relations", "health", "inventory", "trend", "flows"] {
    request(k, "", 0)
  }
  s.points.clear()
  s.active = blank()
  s.truncated = false
  s.loading = false
  s.error = ""
  s.flow = -1
  s.page = 0
  s.flows.clear()
  if s.live {
    s.active = s.latest
    load_selected()
    load_flows()
    return
  }
  if !s.available {
    s.error = "历史存储不可用"
    return
  }
  if s.to > available_end() {
    s.waiting_snapshot = true
    s.error = "等待提交"
    return
  }
  if first() <= s.now - (if old() { 86400 } else { 1800 }) {
    s.error = "时段已过期，请重新选择"
    return
  }
  s.loading = true
  if old() {
    request("inventory", "inventory?" + period(), 40)
  } else {
    request("health", "health?" + period(), 2)
    request("relations", "relationships?" + period(), 40)
  }
}

///|
fn status_error(code : Int32) -> String {
  match code {
    400 => "范围已过期或查询条件无效"
    429 => "查询繁忙"
    504 => "查询超时"
    _ => "暂不可用"
  }
}

///|
/// Successful reads replace only the requested committed interval. A newer
/// stream sample may already exist when the HTTP response arrives.
fn reconcile_series(
  m : Map[Int32, Sample],
  rows : Array[Record],
  now : Int32,
  end : Int32,
  width : Int32,
) -> Unit {
  for ts in m.keys().to_array() {
    if ts <= now - width || (ts > end - width && ts <= end) {
      m.remove(ts)
    }
  }
  for r in rows {
    let ts = num(r, "ts")
    if ts > now - width && ts <= end {
      m[ts] = sample(r)
    }
  }
}

///|
fn apply_data(k : String, body : String, code : Int32) -> Unit raise {
  if k == "offline" {
    if s.now == 0 {
      paint("notice", "实时连接中断 · 自动重连中")
    }
    s.connected = false
    if s.live {
      request("trend", "", 0)
    }
    s.latest = blank()
    if s.live {
      s.active = s.latest
      s.points.clear()
      s.flows.clear()
    }
    return
  }
  if code != 200 && code != 206 {
    let msg = if code == 410 {
      if body.contains("partial") {
        "部分明细已过期，请缩短查询时段"
      } else {
        "明细已过期"
      }
    } else {
      status_error(code)
    }
    match k {
      "trend" => s.series_error = msg
      "flows" => s.flow_error = msg
      "status" => s.available = false
      "history" => {
        s.history_end = 0
        s.refill = true
        if !s.waiting_snapshot {
          s.error = "趋势" + msg
        }
      }
      "health" => s.error = "采集状态" + msg
      _ => {
        s.loading = false
        s.error = msg
      }
    }
    return
  }
  if code == 206 {
    s.truncated = true
  }
  let parsed = @json.parse(body)
  match k {
    "live" => {
      let f : @wire.Summary = @json.from_json(parsed)
      let t = f.window.to_int()
      if !s.connected || t != s.now + 1 {
        s.refill = true
      }
      let refresh = s.refill ||
        t % 10 == 0 ||
        s.waiting_snapshot ||
        s.flow_error == "等待提交"
      s.connected = true
      s.now = t
      if refresh {
        request("status", "status", 1)
      }
      let current = blank()
      for h in f.hosts {
        current.hosts[h.id] = h
        ignore(current.intern(item(0, h.id)))
      }
      let mut partial = f.conflicts > 0
      for a in f.agents {
        current.agents[a.node] = a
        current.health[a.node] = a.status
        if a.status != "online" && a.status != "recovered" {
          partial = true
        }
      }
      for id, ports in f.listening {
        current.listening[id] = ports
        ignore(current.intern(item(1, who(id).0, p=id)))
      }
      current.aggregate(f.relations)
      s.latest = current
      let mut cnt = 0
      for r in f.relations {
        cnt += r.active
      }
      s.timeline[t] = {
        tx: f.unique,
        rx: 0UL,
        raw: f.raw,
        peak: f.unique,
        peak_ts: t,
        active: cnt,
        observed: if f.hosts.is_empty() ||
          (f.conflicts > 0 && f.relations.is_empty()) {
          0
        } else {
          1
        },
        flags: if partial {
          8
        } else {
          0
        },
        conflicts: f.conflicts,
      }
      if s.timeline.length() > 1800 {
        for x in s.timeline.keys().to_array() {
          if x <= t - 1800 {
            s.timeline.remove(x)
          }
        }
      }
      if s.live {
        s.active = current
        s.end = t
        s.from = t
        s.to = t
        if s.selected == "" && !f.hosts.is_empty() {
          s.selected = "h" + f.hosts[0].id
          load_selected()
        }
        if selected() is Some(v) {
          s.points[t] = { ..s.timeline[t], tx: v.tx, rx: v.rx, }
        }
        if s.points.length() > 300 {
          for x in s.points.keys().to_array() {
            if x <= t - 300 {
              s.points.remove(x)
            }
          }
        }
      } else if first() <= t - (if old() { 86400 } else { 1800 }) {
        if !s.active.groups[0].is_empty() || s.loading {
          for name in ["relations", "inventory", "health", "flows", "trend"] {
            request(name, "", 0)
          }
          s.loading = false
        }
        s.active = blank()
        s.error = "当前选择已过期，请重新选择"
        s.flows.clear()
      } else if short() {
        s.flows.clear()
        s.flow = -1
      }
    }
    "status" => {
      let r : Record = @json.from_json(parsed)
      let before = s.available
      s.available = r.get("available") == Some(true)
      let prev = available_end()
      let dropped = s.dropped
      s.committed = num(r, "committed")
      s.rolled = num(r, "rolled")
      s.dropped = str(r, "dropped")
      s.pressure = r.get("pressure") == Some(true)
      if s.available {
        if s.refill ||
          dropped != s.dropped ||
          (old() && prev != available_end()) ||
          (!s.live && s.history_end < s.to && available_end() >= s.to) ||
          !before ||
          s.pressure ||
          (s.live && (s.timeline.length() < s.span.min(120) || s.now % 60 == 0)) {
          backfill()
          if s.live && (s.refill || !before || dropped != s.dropped) {
            load_selected()
          }
          s.refill = false
        }
        if !s.live && (s.waiting_snapshot || !before) {
          snapshot()
        } else if s.flow_error == "等待提交" {
          load_flows()
        }
      }
    }
    "relations" => {
      let rs : Array[@wire.Relation] = @json.from_json(parsed)
      s.active.aggregate(rs)
      s.loading = false
      load_selected()
      load_flows()
    }
    _ => {
      let rows : Array[Record] = @json.from_json(parsed)
      match k {
        "inventory" => {
          s.active.inventory(rows)
          s.loading = false
          load_selected()
          load_flows()
        }
        "health" =>
          for r in rows {
            let n = str(r, "node")
            s.active.health[n] = str(r, "health")
            if num(r, "ts") == s.to &&
              ["online", "recovered", "impaired"].contains(str(r, "health")) {
              ignore(s.active.intern(item(0, n)))
            }
          }
        "flows" => {
          s.flow_error = ""
          s.flows = rows
        }
        "history" | "trend" => {
          if k == "history" && s.error.has_prefix("趋势") {
            s.error = ""
          }
          let m = if k == "history" { series() } else { s.points }
          let end = if k == "history" { s.history_end } else { s.trend_end }
          let width = if old() {
            86400
          } else if k == "history" {
            1800
          } else {
            300
          }
          reconcile_series(
            m,
            rows,
            if k == "trend" {
              end
            } else {
              s.now
            },
            end,
            width,
          )
        }
        _ => ()
      }
    }
  }
}
