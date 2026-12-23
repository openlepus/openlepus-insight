///|
/// A repeated terminal observation or a stale snapshot cannot charge bytes again.
#export_name("unaccounted")
pub fn unaccounted(previous : UInt64, observed : UInt64) -> UInt64 {
  if observed > previous {
    observed - previous
  } else {
    0UL
  }
}
