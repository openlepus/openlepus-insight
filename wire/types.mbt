///|
#derive(Eq, Hash, ToJson, FromJson)
pub(all) struct Owner {
  pid : Int32
  start : UInt64
  name : String
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Row {
  life : Lifecycle?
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
  report : Report?
  services : Array[Listener]?
  node : String
  window : UInt64
  scan_ms : Int32
  rows : Array[Row]
  listens : Array[String]
}

///|
#derive(ToJson, FromJson)
pub(all) struct Edge {
  first : Lifecycle?
  second : Lifecycle?
  a : String
  b : String
  ab : UInt64
  ba : UInt64
  status : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct Frame {
  ambiguous : Array[Observation]
  agents : Array[AgentState]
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

///|
/// Distinguish immutable connect/accept evidence from sampled descriptor owners.
#derive(Eq, ToJson, FromJson)
pub(all) struct Lifecycle {
  instance : UInt64
  role : String
  actor : Owner?
  closed : Bool
  reset : Bool
  ended_ns : UInt64
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Listener {
  protocol : String
  address : String
  port : Int32
  owners : Array[Owner]
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Report {
  version : Int32
  agent_version : String
  boot : String
  mode : String
  reason : String
  events : Array[String]
  reconciled : UInt64
  lost : UInt64
  failed : UInt64
  gaps : Int32
  omitted : Int32
  late : Int32
  active : Int32
  closed : Int32
  unknown : Int32
  part : Int32
  parts : Int32
  records : Int32
}

///|
#derive(ToJson, FromJson)
pub(all) struct AgentState {
  node : String
  address : String
  status : String
  last : UInt64
  scan_ms : Int32
  bytes : Int32
  report : Report?
}

///|
/// Retain ambiguous same-window instances without adding them to unique bytes.
#derive(ToJson, FromJson)
pub(all) struct Observation {
  node : String
  row : Row
}

///|
/// Compact browser summary. The same identifiers and directions are used for
/// live relationships and stored rows. Byte counters travel as decimal strings.
#derive(ToJson, FromJson)
pub(all) struct Relation {
  host_a : String
  host_b : String
  proc_a : String
  proc_b : String
  service_host : String
  service_ip : String
  service_port : Int32
  service_side : Int32
  ab : UInt64
  ba : UInt64
  active : Int32
  closed : Int32
  opened : Int32
  quality : Int32
}

///|
#derive(ToJson, FromJson)
pub(all) struct Summary {
  window : UInt64
  raw : UInt64
  unique : UInt64
  conflicts : Int32
  agents : Array[AgentState]
  hosts : Array[Host]
  relations : Array[Relation]
  listening : Map[String, Array[String]]
}
