// In-memory only. No database URL, customer data or network.
import { PGlite } from '@electric-sql/pglite'
import assert from 'node:assert/strict'
const db = new PGlite()
const run = sql => db.transaction(tx=>tx.exec(sql))
const hold = `SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '10s';
DO $check$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_class WHERE oid='public.demo_orders'::regclass
     AND relkind='r' AND NOT relispartition)
    OR EXISTS (SELECT 1 FROM pg_inherits WHERE inhparent='public.demo_orders'::regclass)
 THEN RAISE EXCEPTION 'Unexpected order table layout'; END IF;
END
$check$;
CREATE FUNCTION public.demo_hold_orders() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog
AS $body$
BEGIN
 RAISE EXCEPTION USING ERRCODE='P0335', MESSAGE='Demo checkout paused';
END
$body$;
REVOKE ALL ON FUNCTION public.demo_hold_orders() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER demo_hold_orders BEFORE INSERT ON public.demo_orders
FOR EACH STATEMENT EXECUTE FUNCTION public.demo_hold_orders();
`
const release = `SET LOCAL lock_timeout = '3s';
DO $check$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.demo_orders'::regclass
   AND tgname='demo_hold_orders' AND tgfoid='public.demo_hold_orders()'::regprocedure
   AND tgtype=6 AND NOT tgisinternal)
 THEN RAISE EXCEPTION 'Hold trigger mismatch'; END IF;
END
$check$;
DROP TRIGGER demo_hold_orders ON public.demo_orders;
DROP FUNCTION public.demo_hold_orders();
`
try {
 await db.exec(`create role anon; create role authenticated; create role service_role bypassrls;
 create table public.demo_orders(id int primary key, status text);
 insert into public.demo_orders values(1,'pending');
 grant select,insert,update on public.demo_orders to anon,authenticated,service_role;`)
 await run(hold)
 await assert.rejects(run(hold),{code:'42723'})
 for(const role of ['anon','authenticated','service_role']){
   await db.exec('set role '+role)
   await assert.rejects(db.exec("insert into public.demo_orders values(2,'new'),(3,'new')"),{code:'P0335'})
   await db.exec('reset role')
 }
 await db.exec("update public.demo_orders set status='reviewing' where id=1")
 assert.deepEqual((await db.query('select * from public.demo_orders')).rows,[{id:1,status:'reviewing'}])
 await run(release)
 await db.exec("insert into public.demo_orders values(2,'new')")
 assert.equal((await db.query('select * from public.demo_orders')).rows.length,2)
 console.log('PASS hold, duplicate install, three roles, existing bill, rollback')
} finally { await db.close() }
