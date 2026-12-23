///|
fn[T] checked(v : Result[T, @duckdb.DuckDBError]) -> T {
  match v {
    Ok(x) => x
    Err(e) => abort(e.message())
  }
}

///|
fn vector(a : FixedArray[Int32]) -> @duckdb.Vector {
  @duckdb.Vector::all_valid(Integer, Int32(a))
}

///|
fn open(path : String, fresh : Bool, _h : Int32) -> @model.Store {
  let mut db = None
  @duckdb.connect(path~, on_ready=fn(v) { db = Some(checked(v)) })
  let conn = db.unwrap()
  fn sql(q : String) -> @duckdb.QueryResult {
    let mut rows = None
    conn.query(q, on_done=fn(v) { rows = Some(checked(v)) })
    rows.unwrap()
  }
  fn exec(q : String) -> Unit {
    ignore(sql(q))
  }
  exec("SET threads=1")
  exec("SET memory_limit='512MiB'")
  if fresh {
    @model.schema(exec)
  }
  fn app(table : String) -> @duckdb.Appender {
    let mut a = None
    conn.create_appender("main", table, on_done=fn(v) { a = Some(checked(v)) })
    a.unwrap()
  }
  let rel = app("rel")
  let flow = app("flow")
  {
    start: fn() { exec("BEGIN") },
    append: fn(detail, b) {
      let vectors = [
        vector(FixedArray::make(b.ids.length(), b.ts)),
        vector(b.ids),
        vector(b.key),
        @duckdb.Vector::all_valid(BigInt, Int64(b.tx)),
        @duckdb.Vector::all_valid(BigInt, Int64(b.rx)),
      ]
      let columns = ["ts", "id", "tag", "tx", "rx"]
      if !detail {
        vectors.push(vector(b.active))
        vectors.push(vector(b.closed))
        columns.push("active")
        columns.push("closed")
      }
      let a = if detail { flow } else { rel }
      checked(a.append_chunk({ columns, vectors, }))
    },
    finish: fn(t, h) {
      checked(rel.flush())
      checked(flow.flush())
      @model.settle(exec, t, h)
    },
    read: fn(k, end) {
      let q = sql(@model.query(k, end))
      let out = []
      for r in 0..<q.row_count() {
        for c in 0..<q.column_count() {
          // Binding 0.9.1 maps BIGINT to Int32 in get_value. Parse the raw decimal cell.
          out.push(
            @string.parse_int64(q.cell(r, c).unwrap()[:]) catch {
              _ => abort("invalid integer")
            },
          )
        }
      }
      out
    },
    close: fn() {
      rel.close(on_done=fn(v) { checked(v) })
      flow.close(on_done=fn(v) { checked(v) })
      conn.close(on_done=fn(v) { checked(v) })
    },
  }
}

///|
fn main {
  @model.run("duckdb", open) catch {
    e => abort(e.to_string())
  }
}
