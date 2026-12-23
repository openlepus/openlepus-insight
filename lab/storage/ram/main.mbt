///|
fn open(_path : String, _fresh : Bool, horizon : Int32) -> @model.Store {
  let rel : Array[Array[@model.Block]] = Array::makei(horizon, _ => [])
  let flow : Array[Array[@model.Block]] = Array::makei(300, _ => [])
  {
    start: fn() { () },
    append: fn(detail, b) {
      let ring = if detail { flow } else { rel }
      let slot = b.ts % ring.length()
      if b.off == 0 {
        ring[slot] = []
      }
      ring[slot].push(b)
    },
    finish: fn(_, _) { () },
    read: fn(k, end) {
      let out = []
      if rel[0].is_empty() {
        return out
      }
      let begin = end - horizon + 1
      let last = rel[0].last().unwrap()
      let size = last.off + last.ids.length()
      match k {
        0 =>
          for t in begin..<(end + 1) {
            let b = rel[t % horizon][0]
            guard b.ts == t else { abort("stale") }
            out.push(t.to_int64())
            out.push(b.tx[7])
            out.push(b.rx[7])
          }
        1 | 2 => {
          let ab = FixedArray::make(size, 0L)
          let ba = FixedArray::make(size, 0L)
          for slot in rel {
            for b in slot {
              for i in 0..<b.ids.length() {
                if k == 1 && b.key[i] != 7 {
                  continue
                }
                let id = b.ids[i]
                ab[id] += b.tx[i]
                ba[id] += b.rx[i]
              }
            }
          }
          if k == 1 {
            for id in 0..<size {
              if id % 20 == 7 {
                out.push(id.to_int64())
                out.push(ab[id])
                out.push(ba[id])
              }
            }
          } else {
            let ids = Array::makei(size, i => i)
            ids.sort_by(fn(x, y) {
              let cmp = (ab[y] + ba[y]).compare(ab[x] + ba[x])
              if cmp == 0 {
                x.compare(y)
              } else {
                cmp
              }
            })
            for id in ids[:size.min(10)] {
              out.push(id.to_int64())
              out.push(ab[id] + ba[id])
            }
          }
        }
        3 => {
          let b = flow[(end - 180) % 300][0]
          guard b.ts == end - 180 else { abort("stale flow") }
          for i in 0..<b.ids.length().min(100) {
            out.push(b.ids[i].to_int64())
            out.push(b.key[i].to_int64())
            out.push(b.tx[i])
            out.push(b.rx[i])
          }
        }
        _ =>
          for ring in [rel, flow] {
            let mut count = 0
            let mut oldest = end
            let mut latest = 0
            for slot in ring {
              for b in slot {
                count += b.ids.length()
                oldest = oldest.min(b.ts)
                latest = latest.max(b.ts)
              }
            }
            out.push(count.to_int64())
            out.push(if count == 0 { 2147483647L } else { oldest.to_int64() })
            out.push(latest.to_int64())
          }
      }
      out
    },
    close: fn() {
      rel.clear()
      flow.clear()
    },
  }
}

///|
fn main {
  @model.run("ram", open) catch {
    e => abort(e.to_string())
  }
}
