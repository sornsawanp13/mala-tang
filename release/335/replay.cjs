// No URL, credentials or network. Only accepts the pinned DDL-only baseline.
const { PGlite } = require('@electric-sql/pglite')
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto')
const { pgDump } = require('@electric-sql/pglite-tools/pg_dump')
const { createHash } = require('node:crypto')
const { readFileSync } = require('node:fs')
const assert = require('node:assert/strict')
const hash = data => createHash('sha256').update(data).digest('hex')
const read = path => readFileSync(path, 'utf8').replaceAll('\r\n','\n').trim()
const base = read(process.argv[2])
assert.equal(hash(base),'bac8ded74acae169fe2bcc27f610a6d99ed54a83f81fab6e8ba8df0837e941fb')
const changes = read(__dirname+'/migrations.csv').split('\n').slice(1).map(line=>{
  const [version,name,path,expected]=line.split(',')
  assert.match(path,/^(supabase\/migrations|release\/335\/history)\/[a-z0-9_]+\.sql$/)
  const sql=read(__dirname+'/../../'+path)
  assert.equal(hash(sql),expected)
  return {version,name,sql}
})
const versions=changes.map(c=>c.version)
assert.equal(versions.length,85)
assert.deepEqual(versions,[...new Set(versions)].sort())

const prerequisites = read(__dirname+'/prerequisites.csv').split('\n').slice(1).map(line=>{
  const [before,path,digest]=line.split(',')
  assert.match(path,/^supabase\/migrations\/[a-z0-9_]+\.sql$/)
  assert.ok(versions.includes(before))
  const sql=read(__dirname+'/../../'+path)
  assert.equal(hash(sql),digest)
  return {before,path,sql}
})
assert.equal(prerequisites.length,2)
const roles='create role anon; create role authenticated; create role service_role;'
const simulatedPlatform=`
create schema extensions;
create extension pgcrypto with schema extensions;
create schema auth;
create schema storage;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select nullif(current_setting('request.jwt.claims',true),'')::jsonb$$;
create table auth.users(id uuid primary key, email text, raw_app_meta_data jsonb,raw_user_meta_data jsonb);
create table auth.sessions(id uuid primary key,user_id uuid references auth.users,created_at timestamptz,not_after timestamptz);
create table storage.buckets(id text primary key,name text unique,public boolean,file_size_limit bigint,allowed_mime_types text[]);
create table storage.objects(id uuid primary key,bucket_id text references storage.buckets,name text,owner_id text,metadata jsonb);
alter table storage.objects enable row level security;
-- Historical platform defaults, exclusively for this disposable in-memory catalog.
alter default privileges in schema public grant execute on functions to anon,authenticated,service_role;
alter default privileges in schema public grant all on tables to anon,authenticated,service_role;
alter default privileges in schema public grant all on sequences to anon,authenticated,service_role;
set check_function_bodies=off;
`
const fixture=`
insert into public.shop_settings(id,shop_name,price_per_100g,delivery_fee) values(1,'QA only',25,0);
insert into public.sales_configuration(id,weighted_sales,product_sales,product_only,mixed_sales,show_images,pos_enabled,customer_display)
values(1,true,true,true,true,true,true,false);
insert into public.payment_configuration(id,bank_name,promptpay_target,slip_mode,cash_enabled,qr_enabled,sound_enabled)
values(1,'','','none',true,false,false);
insert into public.sauce_settings(id) values(1);
insert into public.ingredients(name,price_per_100g,stock_grams) values('Fixture A',25,600),('Fixture B',29,300);
insert into public.orders(order_number,total_amount,payment_method) values('QA-REPLAY-A',65,'cash'),('QA-REPLAY-B',85,'cash');
`
const summary=`select (select count(*) from pg_tables where schemaname='public') as tables,(select count(*) from pg_tables where schemaname='public' and rowsecurity) as rls,(select count(*) from pg_policies where schemaname='public') as policies,(select count(*) from pg_policies where schemaname='storage' and tablename='objects') as storage_policies,(select count(*) from pg_proc where pronamespace='public'::regnamespace and prokind='f') as functions,(select count(*) from pg_proc where pronamespace=to_regnamespace('shop_internal') and prokind='f') as internal,(select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid where not t.tgisinternal and c.relnamespace='public'::regnamespace) as triggers,(select count(*) from information_schema.columns where table_schema='public') as columns`
const start=()=>PGlite.create({extensions:{pgcrypto}})
let stage='initial'
async function apply(pg) {
  for(const {version,name,sql} of changes){
    for(const step of prerequisites.filter(x=>x.before===version)){
      stage=step.path
      await pg.exec('begin;'+step.sql+'\ncommit;')
      console.log('PREREQ',stage)
    }
    if(version==='20261214024435'){
      stage='pickup rollback with pending order'
      await pg.exec(`begin;
        update public.payment_configuration set qr_enabled=true,qr_profiles='{"accounts":[{"label":"QA","bank":"","code":"","target":"0000000000"}],"primary":"dynamic","fallback":"none","dynamicEnabled":true,"staticEnabled":false,"apiEnabled":false,"dynamicIndex":0,"staticIndex":0}' where id=1;
        insert into public.orders(order_number,payment_method,total_amount)
          values('QA-REPLAY-PENDING','promptpay',12);
        savepoint before_pickup;`)
      const readBill=async()=> (await pg.query("select payment_status,promptpay_snapshot,total_amount from public.orders where order_number='QA-REPLAY-PENDING'")).rows
      const pending=await readBill()
      assert.equal(pending.length,1)
      assert.equal(pending[0].payment_status,'pending')
      assert.equal(pending[0].promptpay_snapshot,'0000000000')
      const previous=(await pg.query(catalog)).rows
      await pg.exec(sql)
      assert.deepEqual((await pg.query(catalog)).rows,pickupExpected)
      await assert.rejects(pg.exec("select 1/0"),{code:'22012'})
      await pg.exec('rollback to savepoint before_pickup')
      assert.deepEqual(await readBill(),pending)
      assert.deepEqual((await pg.query(catalog)).rows,previous)
      await pg.exec('rollback')
      console.log('PASS reverted pickup migration without changing pending QR bill')
    }
    stage=version+' '+name
    await pg.exec('begin')
    try{
      await pg.exec(sql)
      await pg.exec('commit')
    } catch(e) {await pg.exec('rollback');throw e}
    console.log('PASS',stage)
  }
}
const catalog=read(__dirname+'/catalog.sql')
const expected=[{"kind":"columns","n":517,"fingerprint":"24f44b6374bba5b0a6c6fa5eb3e8f9f2"},{"kind":"execute","n":279,"fingerprint":"82d0dd9a8caa278d27daf2cca065b0e3"},{"kind":"functions","n":279,"fingerprint":"b571b87876db52ec39b26fa05860ba7e"},{"kind":"policies","n":133,"fingerprint":"4c7745d46da209792404254731d29b9d"},{"kind":"triggers","n":52,"fingerprint":"cf40687800cfa7a7ba9af2a55d065da0"}]
const pickupExpected=[{"kind":"columns","n":511,"fingerprint":"dadf4c873ee61caed0f0023c0aa48760"},{"kind":"execute","n":277,"fingerprint":"059399fe655c1144bcbfab7b63728c3d"},{"kind":"functions","n":277,"fingerprint":"2a0edc238019b4ebea493a9647db3ddd"},{"kind":"policies","n":131,"fingerprint":"279167d26a47e4829bd4961c58a6f155"},{"kind":"triggers","n":51,"fingerprint":"e9a0b1d5103571a98cc03164c9b72f17"}]
async function state(pg) {
  const contents = []
  for(const query of [
    summary, catalog,
    'select order_number,total_amount,payment_method from public.orders order by order_number',
    'select name,stock_grams,price_per_100g from public.ingredients order by name',
    'select shop_name,price_per_100g from public.shop_settings',
    'select cash_enabled,qr_enabled from public.payment_configuration',
    'select id,public from storage.buckets order by id'
  ]) contents.push((await pg.query(query)).rows)
  return contents
}
async function dump(pg) {
  const data=await (await pgDump({pg,args:['--no-owner']})).text()
  await pg.exec('rollback; set default_transaction_read_only=off; set search_path=public,extensions')
  return {data,digest:hash(data)}
}
async function restore(image,want) {
  assert.equal(hash(image.data),image.digest,'backup checksum')
  const db=await start()
  await db.exec(roles)
  const sql=image.data.replace(/^\\(?:un)?restrict .*$/gm,'').replace(/^CREATE SCHEMA public;$/gm,'CREATE SCHEMA IF NOT EXISTS public;')
  await db.exec(sql)
  await db.exec('set search_path=public,extensions')
  assert.deepEqual(await state(db),want)
  await db.close()
  console.log('PASS',stage)
}
async function main(){
  const pg=await start()
  await pg.exec(roles+simulatedPlatform)
  stage='baseline'
  await pg.exec(base)
  stage='fixtures'
  await pg.exec(fixture)
  await pg.exec('set check_function_bodies=on; set search_path=public, extensions')
  const before=await state(pg)
  stage='baseline dump'
  const initial=await dump(pg)
  await assert.rejects(restore({...initial,data:initial.data+'x'},before),/backup checksum/)
  stage='failed change'
  await pg.exec('begin')
  await pg.exec(changes[0].sql)
  await assert.rejects(pg.exec('select 1/0'),{code:'22012'})
  await pg.exec('rollback')
  assert.deepEqual(await state(pg),before)
  console.log('PASS damaged archive refused and rollback after injected failure')
  await apply(pg)
  stage='post-migration comparison'
  const after=await state(pg)
  console.log(after[0],after[1])
  assert.deepEqual(after.slice(2,6),before.slice(2,6))
  assert.deepEqual(after[0],[{tables:55,rls:55,policies:117,storage_policies:16,functions:175,internal:101,triggers:52,columns:517}])
  stage='upgraded dump'
  const upgraded=await dump(pg)
  await pg.close()
  stage='restore upgraded'
  await restore(upgraded,after)
  stage='restore previous'
  await restore(initial,before)
  stage='compare test reference'
  assert.deepEqual(after[1],expected)
  console.log('PASS 85 ledger entries + 2 prerequisites, synthetic bills, inventory, definitions, recovery')
}
main().catch(e=>{console.error('STOP',stage,e.code,e.message.slice(0,450),e.hint,e.position,e.where?.slice(0,220));process.exitCode=1})
