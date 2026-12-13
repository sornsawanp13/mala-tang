// Offline only. Never accepts a connection string or any production data.
const { PGlite } = require('@electric-sql/pglite')
const { pgDump } = require('@electric-sql/pglite-tools/pg_dump')
const { readFileSync } = require('node:fs')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')
const read = path => readFileSync(__dirname + '/' + path, 'utf8').replaceAll('\r','').trim()
const hash = s => createHash('sha256').update(s).digest('hex')
const versions = ['20261204142918','20261211133154','20261213041921']
const files = read('migrations.csv').split('\n').slice(1).filter(line => versions.includes(line.split(',')[0]))
assert.deepEqual(files.map(line => line.split(',')[0]), versions)
const delta = files.map(line => {
  const [,,src,expected] = line.split(',')
  assert.match(src,/^supabase\/migrations\/[a-z0-9_]+\.sql$/)
  const sql = read('../../'+src)
  assert.equal(hash(sql),expected)
  return sql
}).join('\n')
const roles = 'create role anon; create role authenticated;'
const internal = ['order_request_limits','order_v5_requests','pos_display_sessions','pos_qr_sales','staff_login_limits','staff_session_revocations']
const fixture = roles + `
create table promotions(discount_value numeric check(discount_value>0), offer_price_per_100g numeric, promotion_type text, discount_type text);
insert into promotions values (4,null,'sale','fixed');
create table payment_configuration(id int primary key,qr_enabled boolean);
insert into payment_configuration values(1,false);
create table sales_configuration(id int primary key,pos_enabled boolean,customer_display boolean,display_qr boolean);
insert into sales_configuration values(1,true,true,true);
create table pos_display_sessions(id uuid primary key,payload jsonb,updated_at timestamptz);
insert into pos_display_sessions values('00000000-0000-0000-0000-000000000001','{"qr":"fixture","total":65}',now());
create table orders(id int generated always as identity primary key, amount numeric, cost numeric);
insert into orders(amount,cost) values(65,18),(85,18),(25,null);
create table stock(id int primary key, grams int check(grams>=0));
insert into stock values(1,600);
` + internal.map(t => (t==='pos_display_sessions'?'':'create table '+t+'(id int);')+
  'alter table '+t+' enable row level security; grant select on '+t+' to authenticated;').join('\n')
async function state(pg){
  const values = []
  for (const query of [
    'select * from public.orders order by id','select * from public.stock','select * from public.promotions',
    'select * from public.sales_configuration','select * from public.payment_configuration',
    'select * from public.pos_display_sessions','select last_value,is_called from public.orders_id_seq',
    "select conname from pg_constraint where conrelid='public.promotions'::regclass order by 1",
    "select to_regprocedure('public.read_pos_display(uuid)') is not null as installed",
    "select relname,relrowsecurity,has_table_privilege('authenticated',oid,'select') as allowed from pg_class where relnamespace='public'::regnamespace and relkind='r' order by 1"
  ]) values.push((await pg.query(query)).rows)
  return values
}
async function backup(pg) {
  const dump = await (await pgDump({pg,args:['--schema=public','--no-owner']})).text()
  await pg.exec('rollback; set default_transaction_read_only=off; set search_path=public')
  const sql = dump.replace(/^\\(?:un)?restrict .*$/gm,'')
  return {sql,digest:hash(sql)}
}
async function restore({sql,digest}) {
  assert.equal(hash(sql),digest,'backup integrity')
  const pg = await PGlite.create()
  await pg.exec(roles)
  await pg.exec(sql.replace(/^CREATE SCHEMA public;$/gm, 'CREATE SCHEMA IF NOT EXISTS public;'))
  await pg.exec('set search_path=public')
  return pg
}
async function verify(pg){
  const status = await state(pg)
  assert.equal(status[8][0].installed,true)
  assert.equal(status[9].filter(r=>internal.includes(r.relname)&&r.relrowsecurity&&!r.allowed).length,6)
  const qr = async () => (await pg.query("select public.read_pos_display('00000000-0000-0000-0000-000000000001') as doc")).rows[0].doc
  await pg.exec('begin; update pos_display_sessions set updated_at=now()')
  assert.deepEqual(await qr(),{total:65})
  await pg.exec('update payment_configuration set qr_enabled=true')
  assert.equal((await qr()).qr,'fixture')
  await pg.exec('update sales_configuration set display_qr=false')
  assert.deepEqual(await qr(),{total:65})
  await pg.exec("update pos_display_sessions set updated_at=now()-interval '11 seconds'")
  assert.equal(await qr(),null)
  await pg.exec("insert into promotions values(0,25,'minimum_weight','fixed');rollback")
  await assert.rejects(pg.exec("insert into promotions values(0,null,'sale','fixed')"),{code:'23514'})
}
async function main(){
  const pg = await PGlite.create()
  await pg.exec(fixture)
  const before = await state(pg), base = await backup(pg)
  await assert.rejects(restore({...base,sql:base.sql+'x'}),/backup integrity/)
  await pg.exec('begin')
  await assert.rejects(pg.exec(delta+'\nupdate stock set grams=-1;'),{code:'23514'})
  await pg.exec('rollback')
  assert.deepEqual(await state(pg),before)
  console.log('PASS corrupted backup rejected and failed migration rolled back')
  await pg.exec('begin;'+delta+'\ncommit;')
  await verify(pg)
  const after = await state(pg), upgraded = await backup(pg)
  assert.deepEqual(after.slice(0,7),before.slice(0,7))
  await pg.close()
  for(const [image,expected] of [[upgraded,after],[base,before]]){
    const copy = await restore(image)
    assert.deepEqual(await state(copy),expected)
    if(image===upgraded) await verify(copy)
    else {
      await copy.exec('begin;'+delta+'\ncommit;')
      await verify(copy)
      assert.deepEqual(await state(copy),after)
    }
    await copy.close()
  }
  console.log('PASS 3 pinned migrations, 2 fresh restores, reapply, QR, pricing, RLS and grants, 10 state comparisons per restore')
}
main().catch(e=>{console.error(e.message,e.code,e.stack?.split('\n').slice(1,4));process.exitCode=1})
