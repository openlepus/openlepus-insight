///|
fn History::offer(self : History, f : @wire.Frame, flows : Array[Flow]) -> Unit {
  if f.window <= self.committed || f.window <= self.last {
    return
  }
  if self.queue.length() >= 10 || flows.length() > 100000 {
    self.dropped += 1UL
    println("history dropped windows: \{self.dropped}")
    self.previous.clear()
    return
  }
  let data = self.encode(f, flows)
  if self.pending + data.length() > 16777216 {
    self.dropped += 1UL
    println("history dropped windows: \{self.dropped}")
    return
  }
  self.pending += data.length()
  self.queue.push((f.window, data))
}

///|
async fn History::connect(self : History, path : String) -> Unit {
  open_db(path)
  ignore(execute(0, command(schema)))
  let value = execute(0, command("SELECT cutoff FROM meta"))
  self.committed = @string.parse_uint64(value[:])
  self.ready = true
}

///|
async fn History::persist(self : History, w : UInt64, data : Bytes) -> Unit {
  if w <= self.committed {
    return
  }
  ignore(execute(0, data))
  self.committed = w
  if w % 60UL == 0UL {
    ignore(
      execute(
        0,
        command(
          "DELETE FROM flow_1s WHERE ts<=\{w}::BIGINT-300;DELETE FROM window_1s WHERE ts<=\{w}::BIGINT-1800;DELETE FROM metric_1s WHERE ts<=\{w}::BIGINT-1800;DELETE FROM agent_1s WHERE ts<=\{w}::BIGINT-1800;DELETE FROM relationship_1s WHERE ts<=\{w}::BIGINT-1800",
        ),
      ),
    )
  }
}

///|
async fn History::writer(self : History, path : String) -> Unit {
  while true {
    try {
      if !self.ready {
        self.connect(path)
      }
      if self.queue.is_empty() {
        @async.sleep(20)
        continue
      }
      let (w, data) = self.queue[0]
      if self.queue.last().unwrap().0 >= w + 10UL {
        self.pending -= self.queue.remove(0).1.length()
        self.dropped += 1UL
        continue
      }
      self.persist(w, data)
      self.pending -= data.length()
      ignore(self.queue.remove(0))
    } catch {
      e => {
        self.ready = false
        println("history unavailable: \{e}")
        close_db()
        @async.sleep(2000)
      }
    }
  }
}
