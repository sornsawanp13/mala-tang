-- Only run against the isolated mala-tang-test fixture. Every section rolls back.
begin;
do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;
create temp table qa_stock_actors as select id,split_part(email,'@',1) label from auth.users where email in ('owner@example.com','pos@example.com');
grant select on qa_stock_actors to authenticated;
insert into public.ingredients(name,category,price_per_100g,weight_options,is_available,stock_grams,uses_shop_price)
select 'QA Opening '||n,'QA TEST ONLY',25,array[50,100],true,null,true from generate_series(1,2) n;
set local role authenticated;
do $$
declare a jsonb;b jsonb;rows_saved int;
begin
 perform set_config('request.jwt.claim.sub',(select id::text from qa_stock_actors where label='owner'),true);
 select jsonb_build_object('name',name,'id',id,'grams',200,'cost',115) into strict a from public.ingredients where name='QA Opening 1';
 select jsonb_build_object('name',name,'id',id,'grams',1000,'cost',125) into strict b from public.ingredients where name='QA Opening 2';
 perform set_config('request.jwt.claim.sub',(select id::text from qa_stock_actors where label='pos'),true);
 begin perform public.opening_ingredient_stock_334(jsonb_build_array(a));raise exception 'accepted staff';exception when insufficient_privilege then null;end;
 perform set_config('request.jwt.claim.sub',(select id::text from qa_stock_actors where label='owner'),true);
 begin perform public.opening_ingredient_stock_334(jsonb_build_array(a,a));raise exception 'accepted duplicate';exception when raise_exception then if sqlerrm not like 'ข้อมูลวัตถุดิบ%' then raise; end if;end;
 begin perform public.opening_ingredient_stock_334(jsonb_build_array(a,b||'{"cost":-1}'::jsonb));raise exception 'accepted invalid';exception when raise_exception then if sqlerrm not like 'ตรวจสอบน้ำหนัก%' then raise; end if;end;
 rows_saved:=public.opening_ingredient_stock_334(jsonb_build_array(a,b));
 if rows_saved<>2 then raise exception 'row count'; end if;
 begin perform public.opening_ingredient_stock_334(jsonb_build_array(b));raise exception 'accepted repeat';exception when raise_exception then if sqlerrm not like 'ข้อมูลวัตถุดิบ%' then raise; end if;end;
 if not exists(select from public.ingredients i join public.inventory_costs c on c.ingredient_id=i.id where i.name='QA Opening 1' and i.stock_grams=200 and c.unit_cost=0.575) then raise exception 'cost mismatch';end if;
end $$;
select name,stock_grams,unit_cost from public.ingredients i join public.inventory_costs c on c.ingredient_id=i.id where name in ('QA Opening 1','QA Opening 2');
rollback;
-- Use only on mala-tang-test. Test input prices never become historical data.
begin;
do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;
create temp table qa_actors as select id,split_part(email,'@',1) label from auth.users
  where email in ('owner@example.com','pos@example.com');
grant select on qa_actors to authenticated,service_role;
select set_config('request.jwt.claim.sub',(select id::text from qa_actors where label='owner'),true);
update public.ingredients set uses_shop_price=true,stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
update public.shop_settings set price_per_100g=25 where id=1;
create temp table qa_setup as select i.id veg,p.id water,s.id soup,gen_random_uuid() shift_id,
  p.stock_quantity start_qty,jsonb_build_array(jsonb_build_object('cooking_method','soup',
  'soup_name',s.name,'spice_level',null,'items',jsonb_build_array(jsonb_build_object(
  'ingredient_id',i.id,'weight_grams',200)),'sauces','[]'::jsonb)) bowls,
  jsonb_build_array(jsonb_build_object('product_id',p.id,'quantity',1)) pieces
  from public.ingredients i,public.products p,public.soups s where i.name='QA TEST ONLY — ผักทดสอบ'
  and s.name='QA TEST ONLY — ซุปทดสอบ' and p.name='QA TEST ONLY — น้ำเปล่า' and p.price=15;
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash)
  select shift_id,id,'QA costs',0 from qa_setup,qa_actors where label='pos';
grant select on qa_setup to authenticated,service_role;
set local role authenticated;
do $$
declare v qa_setup%rowtype; base uuid; broth uuid; result jsonb; flags jsonb;
  enabled boolean; phase int; entry jsonb; sale_id uuid; online_id uuid; ticket uuid;
  day date:=(now() at time zone 'Asia/Bangkok')::date; n int; history jsonb;
begin
 select * into strict v from qa_setup;
 flags:=public.read_shop_features();
 select count(*) into n from jsonb_array_elements(public.shop_finance_report_327('2026-12-01','2026-12-05')->'orders') line
 where (line->>'number' between 'MT-000115' and 'MT-000123' or line->>'number'='MT-000132')
   and line->'costs_ready'='false' and line->'gross_profit'='null' and line->'recorded_cost'='null';
 if n<>10 then raise exception 'Incomplete legacy bills %',n; end if;
 insert into public.inventory_units(name,dimension) values('QA checkout unit','custom') returning id into base;
 broth:=public.create_inventory_resource('QA soup cost','soup',base);
 perform public.save_inventory_usage_rule(broth,'soup_bowl',2,p_soup_id=>v.soup,p_active=>true);
 insert into public.inventory_costs(ingredient_id,unit_cost) values(v.veg,0.05)
   on conflict(ingredient_id) do update set unit_cost=excluded.unit_cost;
 for phase in 1..3 loop
   enabled:=phase<>2;
   perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('show_costs',enabled));
   result:=public.change_stock_328('resource',broth,10,'stock_in',base,20,'QA','QA-'||phase,current_date+10);
   if (result?'average_cost')<>enabled then raise exception 'Received cost %',phase; end if;
   if not exists(select 1 from public.visible_inventory_328() where id=broth
        and cost_per_base_unit is not distinct from case when enabled then 2 end)
     then raise exception 'Resource cost %',phase; end if;
   history:=public.inventory_history_328(day,day,'resource',broth);
   if jsonb_array_length(history)<1 or exists(select 1 from jsonb_array_elements(history) h
       where (h?'unit_cost')<>enabled) then raise exception 'History cost %',phase; end if;
   if exists(select from public.inventory_resource_movements where resource_id=broth)<>enabled then
     raise exception 'Movement visibility %',phase;end if;
   if phase=2 then
     set local role service_role;
     result:=public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),
       'request_token',encode(extensions.gen_random_bytes(32),'hex'),'payment_method','cash','customer_name','QA costs',
       'expected_total',65,'order_service','takeaway','bowls',v.bowls,'products',v.pieces));
     online_id:=(result->>'order_id')::uuid;
     set local role authenticated;
     if not public.accept_customer_order(online_id) or not public.confirm_cash_payment(online_id)
       then raise exception 'Online payment'; end if;
     perform set_config('request.jwt.claim.sub',(select id::text from qa_actors where label='pos'),true);
     ticket:=gen_random_uuid();
     begin
       perform public.pos_checkout_contact(v.shift_id,ticket,v.bowls,v.pieces,100,64,'cash',null,'','');
       raise exception 'incorrect POS price allowed';
     exception when raise_exception then
       if sqlerrm not in ('Total changed or insufficient cash','Total changed') then raise;end if;
     end;
     result:=public.pos_checkout_contact(v.shift_id,ticket,v.bowls,v.pieces,100,65,'cash',null,'','');
     sale_id:=(result->>'order_id')::uuid;
     if (public.pos_checkout_contact(v.shift_id,ticket,v.bowls,v.pieces,100,65,'cash',null,'','')->>'order_id')::uuid
        is distinct from sale_id then raise exception 'Repeated POS sale'; end if;
     begin
       perform public.visible_inventory_328();
       raise exception 'Cashier read costs';
     exception when insufficient_privilege then null; end;
     perform set_config('request.jwt.claim.sub',(select id::text from qa_actors where label='owner'),true);
   end if;
 end loop;
 -- Update the current cost after checkout. Both paid transactions retain their recorded unit costs.
 update public.inventory_costs set unit_cost=0.09 where ingredient_id=v.veg;
 if (select count(*) from public.order_cost_snapshots where order_id in (sale_id,online_id)
    and cost_complete and total_cost=17 and extra_resource_cost=4
    and (line_unit_costs_327->>v.veg::text)::numeric=0.05
    and (line_unit_costs_327->>v.water::text)::numeric=3)<>2 then raise exception 'Snapshots'; end if;
 select count(*) into n from jsonb_array_elements(public.shop_finance_report_327(day,day)->'orders') line
   where (line->>'id')::uuid in (sale_id,online_id) and line->'costs_ready'='true'
   and (line->>'gross_profit')::numeric=48 and (line->>'revenue')::numeric=65;
 if n<>2 then raise exception 'Gross profit %',n; end if;
 if (select stock_grams from public.ingredients where id=v.veg) is distinct from 1600
    or (select stock_quantity from public.products where id=v.water) is distinct from v.start_qty-2
    or (select stock_quantity from public.visible_inventory_328() where id=broth) is distinct from 26
    or (select count(*) from public.pos_receipts where order_id=sale_id and change_amount=35)<>1
    then raise exception 'Inventory or receipt mismatch'; end if;
 if flags is distinct from public.read_shop_features() then raise exception 'Feature drift'; end if;
end $$;
select '10 legacy nulls, 3 cost phases, 2 mixed checkouts, POS retry and stock verified' as result;
rollback;

-- Use only on mala-tang-test. Test input prices never become historical data.
begin;
do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;
create temp table qa_actors as select id,split_part(email,'@',1) label from auth.users
  where email in ('owner@example.com','pos@example.com');
grant select on qa_actors to authenticated,service_role;
select set_config('request.jwt.claim.sub',(select id::text from qa_actors where label='owner'),true);
update public.ingredients set uses_shop_price=true,stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
update public.shop_settings set price_per_100g=25 where id=1;
create temp table qa_setup as select i.id veg,p.id water,s.id soup,gen_random_uuid() shift_id,
  p.stock_quantity start_qty,jsonb_build_array(jsonb_build_object('cooking_method','soup',
  'soup_name',s.name,'spice_level',null,'items',jsonb_build_array(jsonb_build_object(
  'ingredient_id',i.id,'weight_grams',200)),'sauces','[]'::jsonb)) bowls,
  jsonb_build_array(jsonb_build_object('product_id',p.id,'quantity',1)) pieces
  from public.ingredients i,public.products p,public.soups s where i.name='QA TEST ONLY — ผักทดสอบ'
  and s.name='QA TEST ONLY — ซุปทดสอบ' and p.name='QA TEST ONLY — น้ำเปล่า' and p.price=15;
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash)
  select shift_id,id,'QA costs',0 from qa_setup,qa_actors where label='pos';
grant select on qa_setup to authenticated,service_role;
set local role authenticated;
do $$
declare v qa_setup%rowtype; a jsonb;b jsonb;r jsonb;k uuid:=gen_random_uuid();oid uuid;bid uuid; n int;
begin
 select * into strict v from qa_setup;
 perform set_config('request.jwt.claim.sub',(select id::text from qa_actors where label='pos'),true);
 a:=public.pos_checkout_contact(v.shift_id,k,v.bowls,v.pieces,null,65,'promptpay',null,'','');
 oid:=(a->>'order_id')::uuid;
 if oid is null or a->>'payment_status' is distinct from 'pending' or (a->>'total_amount')::numeric is distinct from 65 or length(coalesce(a->>'promptpay_id',''))<10 then raise exception 'QR setup';end if;
 b:=public.pos_checkout_contact(v.shift_id,gen_random_uuid(),v.bowls,'[]',null,50,'promptpay',null,'','');
 bid:=(b->>'order_id')::uuid;
 r:=public.pos_pending_qr_sales(v.shift_id);
 if position(oid::text in r::text)=0 or position(bid::text in r::text)=0 then raise exception 'pending link %',jsonb_typeof(r);end if;
 if not public.pos_cancel_qr_sale(bid,v.shift_id,'QA uncollected',true) then raise exception 'cancel';end if;
 if not public.pos_confirm_qr_sale(oid,v.shift_id,true) then raise exception 'confirm';end if;
 perform public.pos_confirm_qr_sale(oid,v.shift_id,true);
 if (select count(*) from pos_receipts where order_id in (oid,bid) and amount=65)<>1 then raise exception 'receipt';end if;
 if not public.pos_close_shift(v.shift_id,0) then raise exception 'close';end if;
end $$;
reset role;
select stock_grams, (select count(*) from pos_receipts where shift_id=v.shift_id) receipts from ingredients i,qa_setup v where i.id=v.veg;
rollback;