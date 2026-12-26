///|
#borrow(input)
extern "C" fn start_job(lane : Int32, input : Bytes) -> Int64 = "history_start"

///|
extern "C" fn poll_job(id : Int64) -> Int32 = "history_poll"

///|
extern "C" fn join_job(id : Int64) -> Bytes = "history_join"

///|
extern "C" fn interrupt_job(lane : Int32) -> Unit = "history_interrupt"

///|
extern "C" fn close_db() -> Unit = "history_close"

///|
fn ctext(buf : Buffer, value : String) -> Unit {
  buf.write_bytesview(@utf8.encode(value, bom=false))
  buf.write_byte(0)
}

///|
fn command(sql : String) -> Bytes {
  let b = Buffer()
  ctext(b, sql)
  b.to_bytes()
}

///|
/// One caller per lane. Keep the lane reserved on cancellation until the
/// native worker finishes, even if the HTTP client goes away.
async fn execute(lane : Int32, input : Bytes) -> String {
  let id = start_job(lane, input)
  guard id != 0L else { fail("history worker") }
  let mut joined = false
  defer (if !joined {
    if lane == 1 || lane == 2 {
      interrupt_job(lane)
    }
    @async.protect_from_cancel(async fn() {
      while poll_job(id) == 0 {
        @async.sleep(1)
      }
    })
    ignore(join_job(id))
  })
  while poll_job(id) == 0 {
    @async.sleep(1)
  }
  let ok = poll_job(id)
  let bytes = join_job(id)
  joined = true
  guard ok == 1 else { fail("history operation") }
  @utf8.decode(bytes)
}

///|
async fn open_db(path : String) -> Unit {
  ignore(execute(3, command(path)))
  ignore(
    execute(
      0,
      command(
        "SET threads=2; SET checkpoint_threshold='64MiB'; SET memory_limit='192MiB'; SET max_temp_directory_size='256MiB'; SET enable_external_access=false",
      ),
    ),
  )
}

///|
fn number(b : Buffer, n : UInt64) -> Unit {
  b.write_byte(1)
  b.write_uint64_le(n)
}

///|
fn field(b : Buffer, s : String) -> Unit {
  b.write_byte(2)
  ctext(b, s.replace_all(old="\u{0}", new="�"))
}

///|
/// Only the writer owns lane zero. The worker has no commit or rollback policy.
async fn transaction(tables : Bytes, commit : String) -> Unit {
  ignore(execute(0, command("BEGIN")))
  errdefer @async.protect_from_cancel(async fn() {
    ignore(execute(0, command("ROLLBACK")) catch { _ => "" })
  })
  ignore(execute(0, b"\x00" + tables))
  ignore(execute(0, command(commit)))
}
