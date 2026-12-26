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
fn socket_inode(target : Bytes) -> UInt64? {
  let end = target.length() - 1
  guard end > 8 &&
    end <= 18 &&
    target[end] == 93 &&
    target.has_prefix(b"socket:[") else {
    return None
  }
  let mut n = 0UL
  for i in 8..<end {
    let digit = target[i].to_int() - 48
    guard digit >= 0 && digit <= 9 else { return None }
    n = n * 10UL + digit.to_uint64()
  }
  if n > 0UL && n <= 0xffff_ffffUL {
    Some(n)
  } else {
    None
  }
}

///|
#borrow(dir)
extern "C" fn rewind_dir(dir : Directory) -> Unit = "rewinddir"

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
    let dir = open_dir(@utf8.encode("/proc/\{pid}/fd\u0000"))
    guard dir_valid(dir) != 0 else { continue }
    defer ignore(close_dir(dir))
    scanned += 1
    // Skip empty descriptor tables. Rewind before reading any ownership
    // evidence so both identity checks still bracket the descriptor scan.
    let buf = FixedArray::make(64, b'\x00')
    if next_link(dir, buf).is_empty() {
      continue
    }
    guard identity(pid) is Some(owner) else { continue }
    rewind_dir(dir)
    let held = []
    while true {
      let target = next_link(dir, buf)
      if target.is_empty() {
        break
      }
      if socket_inode(target) is Some(ino) && index.get(ino) is Some(row) {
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

///|
#external
priv type Stream

///|
#borrow(path, mode)
extern "C" fn open_record(path : Bytes, mode : Bytes) -> Stream = "fopen"

///|
#borrow(s)
extern "C" fn close_record(s : Stream) -> Int32 = "fclose"

///|
#borrow(s)
extern "C" fn at_eof(s : Stream) -> Int32 = "feof"

///|
#borrow(s)
extern "C" fn file_error(s : Stream) -> Int32 = "ferror"

///|
#borrow(s, dst)
extern "C" fn read_bytes(
  dst : FixedArray[Byte],
  size : UInt64,
  n : UInt64,
  s : Stream,
) -> UInt64 = "fread"

///|
#borrow(s)
extern "C" fn stream_valid(s : Stream) -> Int32 = "stream_valid"

///|
/// Reject partial stat reads. A changing or vanished process has no safe owner.
fn read_record(path : Bytes) -> Bytes {
  let s = open_record(path, b"re\x00")
  guard stream_valid(s) != 0 else { return b"" }
  defer ignore(close_record(s))
  let buf = FixedArray::make(4095, b'\x00')
  let n = read_bytes(buf, 1UL, buf.length().to_uint64(), s)
  guard at_eof(s) != 0 && file_error(s) == 0 else { return b"" }
  Bytes::from_array(buf[:n.to_int()])
}

///|
#borrow(dir)
extern "C" fn descriptor(dir : Directory) -> Int32 = "dirfd"

///|
#borrow(name, buf)
extern "C" fn read_link(
  fd : Int32,
  name : Bytes,
  buf : FixedArray[Byte],
  size : UInt64,
) -> Int64 = "readlinkat"

///|
fn next_link(dir : Directory, buf : FixedArray[Byte]) -> Bytes {
  while true {
    let name = entry(dir)
    if name.is_empty() {
      return b""
    }
    if name[0] == 46 {
      continue
    }
    let n = read_link(descriptor(dir), name + b"\x00", buf, 64UL)
    if n > 0L && n < 64L {
      return Bytes::from_array(buf[:n.to_int()])
    }
  }
  b""
}
