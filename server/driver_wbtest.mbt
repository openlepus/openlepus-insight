///|
async fn check_driver() -> Unit {
  defer close_db()
  open_db(":memory:")
  ignore(execute(0, command("create table samples(n ubigint, tag varchar)")))
  let b = Buffer()
  ctext(b, "samples")
  number(b, 18446744073709551615UL)
  field(b, "峰值")
  b.write_byte(4)
  b.write_byte(0)
  let failed = try {
    transaction(b.to_bytes() + b"missing_table\x00\x00", "COMMIT")
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(execute(1, command("select count(*) from samples")), "0")
  transaction(b.to_bytes(), "COMMIT")
  assert_eq(
    execute(1, command("select n from samples")),
    "18446744073709551615",
  )
  ignore(execute(0, command("begin;delete from samples;rollback")))
  assert_eq(execute(2, command("select tag from samples")), "峰值")
}
