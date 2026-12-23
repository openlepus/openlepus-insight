///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Owner {
  pid : Int32
  start : UInt64
  name : String
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Row {
  src : String
  dst : String
  owner : Owner?
  cookie : UInt64
  tx : UInt64
  rx : UInt64
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Batch {
  node : String
  window : UInt64
  scan_ms : Int32
  rows : Array[Row]
  listens : Array[String]
}

///|
#derive(ToJson, FromJson)
pub(all) struct Edge {
  a : String
  b : String
  ab : UInt64
  ba : UInt64
  status : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct Frame {
  hosts : Array[Host]
  links : Array[Link]
  window : UInt64
  nodes : Array[String]
  listeners : Array[String]
  raw : UInt64
  unique : UInt64
  pairs : Int32
  singles : Int32
  conflicts : Int32
  skew : Int32
  edges : Array[Edge]
}

///|
#derive(ToJson, FromJson)
pub(all) struct Host {
  id : String
  processes : Array[String]
  ports : Array[String]
}

///|
#derive(ToJson, FromJson)
pub(all) struct Link {
  left : String
  right : String
  external : Bool
  ab : UInt64
  ba : UInt64
  flows : Array[Edge]
}
