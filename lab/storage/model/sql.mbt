///|
pub fn schema(exec : (String) -> Unit) -> Unit {
  exec(
    "CREATE TABLE rel(ts INTEGER,id INTEGER,tag INTEGER,tx BIGINT,rx BIGINT,active INTEGER,closed INTEGER)",
  )
  exec(
    "CREATE TABLE flow(ts INTEGER,id INTEGER,tag INTEGER,tx BIGINT,rx BIGINT)",
  )
}

///|
pub fn settle(exec : (String) -> Unit, t : Int32, h : Int32) -> Unit {
  if t >= h {
    exec("DELETE FROM rel WHERE ts=\{t-h}")
    exec("DELETE FROM flow WHERE ts=\{t-300}")
  }
  exec("COMMIT")
}
