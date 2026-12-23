///|
/// Borrowed from a generated skeleton owner. Destroy the owner after all rings.
#external
pub type Skeleton

///|
#external
pub type BpfMap

///|
#external
pub type Ring

///|
#borrow(handle)
pub extern "C" fn load(handle : Skeleton) -> Int32 = "bpf_object__load_skeleton"

///|
#borrow(handle)
pub extern "C" fn attach(handle : Skeleton) -> Int32 = "bpf_object__attach_skeleton"

///|
#borrow(handle)
pub extern "C" fn resize(handle : BpfMap, capacity : UInt32) -> Int32 = "bpf_map__set_max_entries"

///|
#borrow(handle)
extern "C" fn fd(handle : BpfMap) -> Int32 = "bpf_map__fd"

///|
#borrow(handle)
pub extern "C" fn poll(handle : Ring, timeout_ms : Int32) -> Int32 = "ring_buffer__poll"

///|
#borrow(handle)
pub extern "C" fn free(handle : Ring) -> Unit = "ring_buffer__free"

///|
/// A borrowed pointer valid only for the duration of the sample callback.
#external
pub type Data

///|
extern "C" fn null_ptr() -> Data = "insight_null"

///|
#borrow(ctx, opts)
extern "C" fn ring_new(
  fd : Int32,
  callback : FuncRef[(Data, Data, UInt64) -> Int32],
  ctx : Data,
  opts : Data,
) -> Ring = "ring_buffer__new"

///|
#borrow(ring)
pub extern "C" fn ring_error(ring : Ring) -> Int64 = "libbpf_get_error"

///|
/// The caller must check ring_error immediately, then defer free on success.
/// No state is retained by libbpf beyond the static callback and map fd.
pub fn subscribe(
  map : BpfMap,
  callback : FuncRef[(Data, Data, UInt64) -> Int32],
) -> Ring {
  ring_new(fd(map), callback, null_ptr(), null_ptr())
}
