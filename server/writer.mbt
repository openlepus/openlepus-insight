///|
fn History::offer(
  self : History,
  f : @wire.Frame,
  flows : Array[Flow],
  summary? : Array[@wire.Relation],
) -> Unit {
  if f.window <= self.committed || f.window <= self.last {
    return
  }
  if self.queue.length() >= 10 || flows.length() > 100000 {
    self.dropped += 1UL
    println("history dropped windows: \{self.dropped}")
    self.previous.clear()
    return
  }
  let data = self.encode(f, flows, summary?)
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
  self.previous.clear()
  self.last = 0UL
  let cutoff = @string.parse_uint64(value[:])
  if cutoff < self.committed {
    // A restored or replaced database can lack origins used by pending ticks.
    self.dropped += self.queue.length().to_uint64()
    self.queue.clear()
    self.pending = 0
    self.cleaned = 0UL
  }
  self.rolled = @string.parse_uint64(
    execute(0, command("SELECT through_ts FROM rollup"))[:],
  )
  self.committed = cutoff
  self.ready = true
}

///|
async fn History::persist(self : History, w : UInt64, data : Bytes) -> Unit {
  if w <= self.committed {
    return
  }
  transaction(data, "UPDATE meta SET cutoff=\{w}; COMMIT")
  self.committed = w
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
      self.maintain(path, w)
      self.pending -= data.length()
      ignore(self.queue.remove(0))
    } catch {
      e => {
        self.ready = false
        println("history unavailable: \{e}")
        while self.readers[0] || self.readers[1] {
          @async.sleep(5)
        }
        close_db()
        @async.sleep(2000)
      }
    }
  }
}
