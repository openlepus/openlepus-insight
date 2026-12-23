///|
#external
priv type Directory

///|
#borrow(path)
extern "C" fn open_dir(path : Bytes) -> Directory = "opendir"

///|
#borrow(dir)
extern "C" fn dir_valid(dir : Directory) -> Int32 = "directory_valid"

///|
#borrow(dir)
extern "C" fn entry(dir : Directory) -> Bytes = "directory_entry"

///|
#borrow(dir)
extern "C" fn close_dir(dir : Directory) -> Int32 = "closedir"

///|
#borrow(path)
extern "C" fn read_record(path : Bytes) -> Bytes = "read_record"

///|
#borrow(dir, name)
extern "C" fn link_target(dir : Directory, name : Bytes) -> Bytes = "link_target"

///|
fn socket_inode(target : String) -> UInt64? {
  guard target[:].strip_prefix("socket:[") is Some(t) &&
    t.strip_suffix("]") is Some(n) else {
    return None
  }
  Some(@string.parse_uint64(n)) catch {
    _ => None
  }
}

///|
/// comm can include spaces, parentheses and newlines. Field 3 starts after
/// the final ')', so starttime (field 22) is at offset 19.
fn parse_stat(pid : Int32, line : String) -> @wire.Owner? {
  let prefix = "\{pid} ("
  guard line.has_prefix(prefix) &&
    line.rev_find(") ") is Some(end) &&
    end >= prefix.length() else {
    return None
  }
  let fields = line[end + 2:].split(" ")
  guard fields.drop(19).next() is Some(t) &&
    (Some(@string.parse_uint64(t)) catch { _ => None }) is Some(start) else {
    return None
  }
  let name = StringBuilder()
  for c in line[prefix.length():end] {
    name.write_char(if c < ' ' || c == '\u007f' { '?' } else { c })
  }
  Some({ pid, start, name: name.to_string(), })
}

///|
fn identity(pid : Int32) -> @wire.Owner? {
  parse_stat(
    pid,
    @utf8.decode_lossy(read_record(@utf8.encode("/proc/\{pid}/stat\u0000"))),
  )
}

///|
fn resolve_proc(index : Map[UInt64, Socket]) -> Int32 raise {
  let proc = open_dir(b"/proc\x00")
  guard dir_valid(proc) != 0 else { fail("cannot open /proc") }
  defer ignore(close_dir(proc))
  let mut scanned = 0
  while true {
    let name = @utf8.decode_lossy(entry(proc))
    if name.is_empty() {
      break
    }
    guard (Some(@string.parse_int(name[:])) catch { _ => None }) is Some(pid) &&
      pid > 0 else {
      continue
    }
    guard identity(pid) is Some(owner) else { continue }
    let dir = open_dir(@utf8.encode("/proc/\{pid}/fd\u0000"))
    guard dir_valid(dir) != 0 else { continue }
    defer ignore(close_dir(dir))
    scanned += 1
    let held = []
    while true {
      let fd = @utf8.decode_lossy(entry(dir))
      if fd.is_empty() {
        break
      }
      if fd.has_prefix(".") {
        continue
      }
      let target = link_target(dir, @utf8.encode(fd + "\u0000"))
      if socket_inode(@utf8.decode_lossy(target)) is Some(ino) &&
        index.get(ino) is Some(row) {
        held.push(row)
      }
    }
    if !held.is_empty() && identity(pid) == Some(owner) {
      for row in held {
        if !row.owners.contains(owner) {
          row.owners.push(owner)
        }
      }
    }
  }
  scanned
}
