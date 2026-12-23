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
    exec(
      "CREATE TABLE rel(ts INTEGER,id INTEGER,tag INTEGER,tx BIGINT,rx BIGINT,active INTEGER,closed INTEGER,PRIMARY KEY(ts,id)) WITHOUT ROWID",
    )
    exec("CREATE INDEX rel_tag ON rel(tag,ts,id)")
    exec(
      "CREATE TABLE flow(ts INTEGER,id INTEGER,tag INTEGER,tx BIGINT,rx BIGINT,PRIMARY KEY(ts,id)) WITHOUT ROWID",
    )
  }
  let rel = db.prepare("INSERT INTO rel VALUES(?,?,?,?,?,?,?)") catch {
    _ => abort("prepare")
  }
  let flow = db.prepare("INSERT INTO flow VALUES(?,?,?,?,?)") catch {
    _ => abort("prepare")
  }
  {
    start: fn() { exec("BEGIN") },
    append: fn(detail, b) {
      let st = if detail { flow } else { rel }
      for i in 0..<b.ids.length() {
        let values : Array[@moondb.Value] = [
          Int(b.ts),
          Int(b.ids[i]),
          Int(b.key[i]),
          Int64(b.tx[i]),
          Int64(b.rx[i]),
        ]
        if !detail {
          values.push(Int(b.active[i]))
          values.push(Int(b.closed[i]))
        }
        st.bind(values) catch {
          _ => abort("bind")
        }
        ignore(st.execute() catch { _ => abort("execute") })
      }
    },
    finish: fn(t, h) { @model.settle(exec, t, h) },
    read: fn(k, end) {
      let rows = db.query(@model.query(k, end), []) catch {
        _ => abort("query")
      }
      let out = []
      for row in rows {
        for value in row.values {
          guard value is Int64(n) else { abort("integer expected") }
          out.push(n)
        }
      }
      out
    },
    close: fn() {
      rel.close()
      flow.close()
      db.close()
    },
  }
}

///|
fn main {
  @model.run("sqlite", open) catch {
    e => abort(e.to_string())
  }
}
