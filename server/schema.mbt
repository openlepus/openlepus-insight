///|
/// Relationships join within a second. Socket origins use a bounded lookback.
let schema : String =
  #|BEGIN;
  #|CREATE TABLE IF NOT EXISTS meta(version INTEGER, cutoff BIGINT);
  #|INSERT INTO meta SELECT 1,0 WHERE NOT EXISTS (SELECT * FROM meta);
  #|SELECT CASE WHEN version<>1 THEN error('unsupported history version') END FROM meta;
  #|CREATE TABLE IF NOT EXISTS window_1s(ts BIGINT,raw_bytes UBIGINT,unique_bytes UBIGINT,paired INTEGER,singles INTEGER,skew INTEGER,conflicts INTEGER,reporting INTEGER,expected INTEGER,active INTEGER,opened INTEGER,closed INTEGER,quality INTEGER);
  #|CREATE TABLE IF NOT EXISTS agent_1s(ts BIGINT,node VARCHAR,health VARCHAR);
  #|CREATE TABLE IF NOT EXISTS metric_1s(ts BIGINT,kind VARCHAR,entity VARCHAR,peer VARCHAR,tx UBIGINT,rx UBIGINT,active INTEGER,opened INTEGER,closed INTEGER,quality INTEGER);
  #|CREATE TABLE IF NOT EXISTS relationship_1s(ts BIGINT,rid INTEGER,host_a VARCHAR,host_b VARCHAR,proc_a VARCHAR,proc_b VARCHAR,service_host VARCHAR,service_ip VARCHAR,service_port INTEGER,service_side INTEGER,ab UBIGINT,ba UBIGINT,active INTEGER,opened INTEGER,closed INTEGER,quality INTEGER);
  #|CREATE TABLE IF NOT EXISTS conflict_1s(ts BIGINT,ordinal INTEGER,node VARCHAR,evidence VARCHAR);
  #|CREATE TABLE IF NOT EXISTS flow_1s(ts BIGINT,rid INTEGER,fid INTEGER,ip_a VARCHAR,port_a INTEGER,cookie_a UBIGINT,instance_a UBIGINT,ip_b VARCHAR,port_b INTEGER,cookie_b UBIGINT,instance_b UBIGINT,ab UBIGINT,ba UBIGINT,quality INTEGER,closed INTEGER,rst INTEGER);
  #|CREATE TABLE IF NOT EXISTS socket_origin(origin BIGINT,slot INTEGER,ip_a VARCHAR,port_a INTEGER,cookie_a UBIGINT,instance_a UBIGINT,ip_b VARCHAR,port_b INTEGER,cookie_b UBIGINT,instance_b UBIGINT);
  #|CREATE TABLE IF NOT EXISTS flow_tick(ts BIGINT,rid INTEGER,fid INTEGER,origin BIGINT,slot INTEGER,ab UBIGINT,ba UBIGINT,flags UTINYINT);
  #|CREATE VIEW IF NOT EXISTS retained_flow AS SELECT * FROM flow_1s UNION ALL SELECT ts,rid,fid,ip_a,port_a,cookie_a,instance_a,ip_b,port_b,cookie_b,instance_b,ab,ba,(flags&15)::INTEGER AS quality,((flags>>4)&1)::INTEGER AS closed,((flags>>5)&1)::INTEGER AS rst FROM flow_tick JOIN socket_origin USING(origin,slot);
  #|CREATE TABLE IF NOT EXISTS rollup(through_ts BIGINT);
  #|INSERT INTO rollup SELECT 0 WHERE NOT EXISTS (SELECT * FROM rollup);
  #|CREATE TABLE IF NOT EXISTS trend_1m(ts BIGINT,kind VARCHAR,entity VARCHAR,peer VARCHAR,tx UHUGEINT,rx UHUGEINT,peak_tx UBIGINT,peak_rx UBIGINT,peak_total UHUGEINT,peak_ts BIGINT,active_max INTEGER,active_avg DOUBLE,opened BIGINT,closed BIGINT,observed INTEGER,quality INTEGER);
  #|COMMIT;
