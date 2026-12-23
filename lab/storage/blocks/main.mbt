///|
fn encode(b : @model.Block, detail : Bool) -> Bytes {
  let buf = Buffer(capacity=b.ids.length() * 32)
  for i in 0..<b.ids.length() {
    buf.write_int_le(b.ids[i])
    buf.write_int_le(b.key[i])
    buf.write_int64_le(b.tx[i])
    buf.write_int64_le(b.rx[i])
    if !detail {
      buf.write_int_le(b.active[i])
      buf.write_int_le(b.closed[i])
    }
  }
  buf.to_bytes()
}

///|
fn read(db : @moonsqlite.SqliteDriver, k : Int32, end : Int32) -> Array[Int64] {
  let out = []
  if k == 4 {
    for table in ["rel", "flow"] {
      let rows = db.query(
        "SELECT coalesce(sum(n),0),coalesce(min(ts),2147483647),coalesce(max(ts),0) FROM \{table}",
        [],
      ) catch {
        _ => abort("counts")
      }
      for i in 0..<3 {
        out.push(rows[0].int64(i) catch { _ => abort("count") })
      }
    }
    return out
  }
  let sql = match k {
    0 => "SELECT ts,n,data FROM rel WHERE base=0 ORDER BY ts"
    3 => "SELECT ts,n,data FROM flow WHERE ts=\{end-180} AND base=0"
    _ => "SELECT ts,n,data FROM rel"
  }
  let st = db.query_stream(sql, []) catch { _ => abort("stream") }
  defer st.close()
  let ab = []
  let ba = []
  while (st.next() catch { _ => abort("read") }) is Some(row) {
    let n = (row.int64(1) catch { _ => abort("n") }).to_int()
    let width = if k == 3 { 24 } else { 32 }
    guard row.values[2] is Blob(data) &&
      n >= 1 &&
      n <= 2048 &&
      data.length() == n * width else {
      abort("corrupt block")
    }
    let first = if k == 0 { 7 } else { 0 }
    let last = if k == 0 { 8 } else if k == 3 { n.min(100) } else { n }
    guard last <= n else { abort("short block") }
    for i in first..<last {
      let offset = i * width
      let id = data.unsafe_read_uint32_le(offset).reinterpret_as_int()
      let tag = data.unsafe_read_uint32_le(offset + 4).reinterpret_as_int()
      let x = data.unsafe_read_uint64_le(offset + 8).reinterpret_as_int64()
      let y = data.unsafe_read_uint64_le(offset + 16).reinterpret_as_int64()
      if k == 0 {
        out.push(row.int64(0) catch { _ => abort("timestamp") })
      }
      if k == 3 {
        out.push(id.to_int64())
        out.push(tag.to_int64())
      }
      if k == 0 || k == 3 {
        out.push(x)
        out.push(y)
        continue
      }
      guard id >= 0 && id <= 100000 else { abort("invalid id") }
      while ab.length() <= id {
        ab.push(0L)
        ba.push(0L)
      }
      if k == 1 && tag != 7 {
        continue
      }
      ab[id] += x
      ba[id] += y
    }
  }
  if k == 1 {
    for id in 0..<ab.length() {
      if id % 20 == 7 {
        out.push(id.to_int64())
        out.push(ab[id])
        out.push(ba[id])
      }
    }
  } else if k == 2 {
    let ids = Array::makei(ab.length(), i => i)
    ids.sort_by(fn(x, y) {
      let cmp = (ab[y] + ba[y]).compare(ab[x] + ba[x])
      if cmp == 0 {
        x.compare(y)
      } else {
        cmp
      }
    })
    for id in ids[:ids.length().min(10)] {
      out.push(id.to_int64())
      out.push(ab[id] + ba[id])
    }
  }
  out
}

///|
fn open(path : String, fresh : Bool, _h : Int32) -> @model.Store {
  let db = @moonsqlite.SqliteDriver::open(path) catch { _ => abort("open") }
  fn exec(sql : String) -> Unit {
    db.exec_script(sql) catch {
      _ => abort(sql)
    }
  }
  exec("PRAGMA journal_mode=WAL")
  exec("PRAGMA synchronous=NORMAL")
  exec("PRAGMA cache_size=-32768")
  if fresh {
    for name in ["rel", "flow"] {
      exec(
        "CREATE TABLE \{name}(ts INTEGER,base INTEGER,n INTEGER,data BLOB,PRIMARY KEY(ts,base)) WITHOUT ROWID",
      )
    }
  }
  let rel = db.prepare("INSERT INTO rel VALUES(?,?,?,?)") catch {
    _ => abort("prepare")
  }
  let flow = db.prepare("INSERT INTO flow VALUES(?,?,?,?)") catch {
    _ => abort("prepare")
  }
  {
    start: fn() { exec("BEGIN") },
    append: fn(detail, b) {
      let st = if detail { flow } else { rel }
      st.bind([
        Int(b.ts),
        Int(b.off),
        Int(b.ids.length()),
        Blob(encode(b, detail)),
      ]) catch {
        _ => abort("bind")
      }
      ignore(st.execute() catch { _ => abort("execute") })
    },
    finish: fn(t, h) { @model.settle(exec, t, h) },
    read: fn(k, end) { read(db, k, end) },
    close: fn() {
      rel.close()
      flow.close()
      db.close()
    },
  }
}

///|
fn main {
  @model.run("blocks", open) catch {
    e => abort(e.to_string())
  }
}
