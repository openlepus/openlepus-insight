///|

///|
extern "C" fn open_diag(v6 : Int32) -> Int32 = "diag_open"

///|
extern "C" fn next_diag(fd : Int32) -> Int32 = "diag_next"

///|
extern "C" fn close_fd(fd : Int32) -> Int32 = "close"

///|
extern "C" fn cookie() -> UInt64 = "diag_cookie"

///|
extern "C" fn inode() -> UInt64 = "diag_inode"

///|
extern "C" fn state() -> Int32 = "diag_state"

///|
extern "C" fn valid() -> Int32 = "diag_valid"

///|
extern "C" fn acked() -> UInt64 = "diag_acked"

///|
extern "C" fn received() -> UInt64 = "diag_received"

///|
extern "C" fn addr(remote : Int32) -> Bytes = "diag_addr"

///|
extern "C" fn port(remote : Int32) -> Int32 = "diag_port"

///|
extern "C" fn proc_begin() -> Int32 = "proc_begin"

///|
extern "C" fn proc_pid() -> Int32 = "proc_pid"

///|
extern "C" fn proc_open(pid : Int32) -> Int32 = "proc_open"

///|
extern "C" fn proc_socket() -> UInt64 = "proc_socket"

///|
extern "C" fn start_ticks() -> UInt64 = "proc_start"

///|
extern "C" fn comm() -> Bytes = "proc_name"

///|

///|
