///|
/// Both wire formats carry the same JSON listener arrays. Reserve the rest
/// of the HTTP body for the first 2048 rows, report and framing.
fn limit_inventory(b : @wire.Batch, budget~ : Int32 = 1048576) -> @wire.Batch {
  guard b.report is Some(meta) && b.services is Some(ports) else { return b }
  let mut used = 0
  let mut n = 0
  for i, port in ports {
    if i >= b.listens.length() {
      break
    }
    let entry = @json.to_json((port, b.listens[i])).stringify()
    used += @utf8.encode(entry).length()
    if used > budget {
      break
    }
    n += 1
  }
  if n == ports.length() && n == b.listens.length() {
    return b
  }
  {
    ..b,
    services: Some(ports[:n].to_owned()),
    listens: b.listens[:n].to_owned(),
    report: Some({
      ..meta,
      omitted: meta.omitted + ports.length().max(b.listens.length()) - n,
    }),
  }
}

///|
/// Build independent retry units. Listener inventory travels once in part zero.
fn fragments(b : @wire.Batch, size~ : Int32 = 2048) -> Array[@wire.Batch] {
  guard b.report is Some(meta) else { return [b] }
  let count = ((b.rows.length() + size - 1) / size).max(1)
  Array::makei(count, i => {
    let end = ((i + 1) * size).min(b.rows.length())
    {
      ..b,
      rows: b.rows[i * size:end].to_owned(),
      report: Some({ ..meta, part: i, parts: count, }),
      services: if i == 0 {
        b.services
      } else {
        None
      },
      listens: if i == 0 {
        b.listens
      } else {
        []
      },
    }
  })
}

///|
fn transient(code : Int32) -> Bool {
  code == 0 || code == 408 || code == 429 || code >= 500
}

///|
async fn send_part(
  url : String,
  token : String,
  body : Bytes,
  kind : String,
  deadline : UInt64,
) -> Int32 {
  for attempt in 0..<2 {
    let now = @env.now()
    if now >= deadline {
      return 408
    }
    let code = @async.with_timeout((deadline - now).min(230UL).to_int(), async fn() {
      let (resp, _) = @http.post(url + "/report", body, headers={
        "Authorization": "Bearer " + token,
        "Content-Type": kind,
      })
      resp.code
    }) catch {
      _ => 0
    }
    if !transient(code) || attempt == 1 {
      return code
    }
    @async.sleep(30)
  }
  0
}

///|
async fn upload(
  url : String,
  token : String,
  b : @wire.Batch,
  compact : Bool,
  profile : Bool,
) -> Bool {
  let parts = fragments(limit_inventory(b))
  let mut ok = true
  let mut next = 0
  let mut cost = 0UL
  let deadline = b.window * 1000UL + 630UL
  @async.with_task_group(fn(g) {
    for _ in 0..<parts.length().min(4) {
      g.spawn_bg(async fn() {
        while next < parts.length() && ok {
          let i = next
          next += 1
          let start = mono_ns()
          let body = if compact {
            @wire.pack(parts[i])
          } else {
            @utf8.encode(encode_part(parts[i]))
          }
          cost += mono_ns() - start
          let kind = if compact { @wire.COMPACT } else { "application/json" }
          let code = send_part(url, token, body, kind, deadline)
          if code != 200 {
            println(
              "window \{b.window} part \{i+1}/\{parts.length()} failed HTTP \{code}",
            )
            ok = false
          }
        }
      })
    }
  })
  if profile {
    println("profile encode_us=\{cost/1000UL}")
  }
  ok
}

///|
/// Stream the repeated scalar fields without constructing a JSON object tree
/// per socket. The standard encoder still quotes every string and nested value.
fn encode_part(b : @wire.Batch) -> String {
  let owners : Map[@wire.Owner, String] = Map([])
  let header = @json.to_json({ ..b, rows: [], })
  guard header is Object(fields) else { return @json.to_json(b).stringify() }
  fields.remove("rows")
  let prefix = header.stringify()
  let out = StringBuilder()
  out.write_stringview(prefix[:prefix.length() - 1])
  out.write_string(",\"rows\":[")
  for i, r in b.rows {
    if i > 0 {
      out.write_char(',')
    }
    out.write_string("{\"src\":")
    out.write_string(Json::string(r.src).stringify())
    out.write_string(",\"dst\":")
    out.write_string(Json::string(r.dst).stringify())
    out.write_string(
      ",\"cookie\":\"\{r.cookie}\",\"tx\":\"\{r.tx}\",\"rx\":\"\{r.rx}\"",
    )
    if r.owner is Some(o) {
      if !owners.contains(o) {
        owners[o] = @json.to_json(o).stringify()
      }
      out.write_string(",\"owner\":")
      out.write_string(owners[o])
    }
    if r.life is Some(l) {
      out.write_string(",\"life\":")
      out.write_string(@json.to_json(l).stringify())
    }
    out.write_char('}')
  }
  out.write_string("]}")
  out.to_string()
}
