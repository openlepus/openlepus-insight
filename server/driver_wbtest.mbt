///|
async test "batch keeps unsigned bytes, rollback and shared read lanes" {
  defer close_db()
  open_db(":memory:")
  ignore(execute(0, command("create table samples(n ubigint, tag varchar)")))
  let b = Buffer()
  ctext(b, "begin")
  ctext(b, "samples")
  number(b, 18446744073709551615UL)
  field(b, "峰值")
  b.write_byte(4)
  b.write_byte(0)
  ctext(b, "")
  ctext(b, "commit")
  ignore(execute(0, b.to_bytes()))
  assert_eq(
    execute(1, command("select n from samples")),
    "18446744073709551615",
  )
  ignore(execute(0, command("begin;delete from samples;rollback")))
  assert_eq(execute(2, command("select tag from samples")), "峰值")
}
