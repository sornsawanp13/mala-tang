-- mala-tang-test only. Run blocks separately. All fixtures roll back.
-- Cash: one receipt and 46.75 change. QR: cancelled, 613 g, 153.25 and zero receipts.
begin;
update public.ingredients set stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
create temp table qa334 as select gen_random_uuid() shift_id, gen_random_uuid() ticket,a.id cashier,jsonb_agg(jsonb_build_object('cooking_method','soup','soup_name',s.name,'spice_level','เผ็ดกลาง','items',jsonb_build_array(jsonb_build_object('ingredient_id',i.id,'weight_grams',w)),'sauces','[]'::jsonb) order by w desc) bowls from ingredients i,soups s,auth.users a,unnest(array[235,378]) w where a.email='pos@example.com' and i.name='QA TEST ONLY — ผักทดสอบ' and s.name='QA TEST ONLY — ซุปทดสอบ' group by a.id;
insert into pos_shifts(id,cashier_id,cashier_name,opening_cash) select shift_id,cashier,'QA334',0 from qa334;
grant select on qa334 to authenticated;
create temp table qa334result(id uuid); grant insert on qa334result to authenticated; set local role authenticated;
do $$ declare v qa334%rowtype; r jsonb; begin select * into strict v from qa334; perform set_config('request.jwt.claim.sub',v.cashier::text,true);
r:=public.pos_checkout_contact(v.shift_id,v.ticket,v.bowls,'[]'::jsonb,200,153.25,'cash',null,'','');
if r->>'order_id' is null or (public.pos_checkout_contact(v.shift_id,v.ticket,v.bowls,'[]'::jsonb,200,153.25,'cash',null,'','')->>'order_id') is distinct from r->>'order_id' then raise exception 'retry mismatch';end if; insert into qa334result values ((r->>'order_id')::uuid);end $$;
reset role;
do $$ begin if (select stock_grams from public.ingredients where name='QA TEST ONLY — ผักทดสอบ') is distinct from 1387 then raise exception 'stock mismatch';end if;end $$;
do $$ declare v qa334%rowtype; begin
select * into strict v from qa334;
begin
 perform public.calculate_bowl_food_total(v.bowls->0->'items');
 raise exception 'Non-POS accepted custom weight';
exception when raise_exception then if sqlerrm <> 'Invalid weight' then raise; end if; end;
end $$;
select count(*) receipts,min(change_amount) change_due from pos_receipts where order_id in (select id from qa334result);
rollback;

begin;
update public.ingredients set stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
create temp table qa334 as select gen_random_uuid() shift_id, gen_random_uuid() ticket,a.id cashier,jsonb_agg(jsonb_build_object('cooking_method','soup','soup_name',s.name,'spice_level','เผ็ดกลาง','items',jsonb_build_array(jsonb_build_object('ingredient_id',i.id,'weight_grams',w)),'sauces','[]'::jsonb) order by w desc) bowls from ingredients i,soups s,auth.users a,unnest(array[235,378]) w where a.email='pos@example.com' and i.name='QA TEST ONLY — ผักทดสอบ' and s.name='QA TEST ONLY — ซุปทดสอบ' group by a.id;
insert into pos_shifts(id,cashier_id,cashier_name,opening_cash) select shift_id,cashier,'QA334',0 from qa334;
grant select on qa334 to authenticated;
create temp table qa334result(id uuid); grant insert on qa334result to authenticated; set local role authenticated;
do $$ declare v qa334%rowtype; r jsonb; begin select * into strict v from qa334; perform set_config('request.jwt.claim.sub',v.cashier::text,true);
r:=public.pos_checkout_contact(v.shift_id,v.ticket,v.bowls,'[]'::jsonb,null,153.25,'promptpay',null,'','');
if r->>'order_id' is null or (public.pos_checkout_contact(v.shift_id,v.ticket,v.bowls,'[]'::jsonb,null,153.25,'promptpay',null,'','')->>'order_id') is distinct from r->>'order_id' then raise exception 'retry mismatch';end if; perform public.pos_cancel_qr_sale((r->>'order_id')::uuid,v.shift_id,'QA334 unpaid test',true); insert into qa334result values ((r->>'order_id')::uuid);end $$;
reset role;
do $$ begin if (select stock_grams from public.ingredients where name='QA TEST ONLY — ผักทดสอบ') is distinct from 2000 then raise exception 'stock mismatch';end if;end $$;
do $$ declare v qa334%rowtype; begin
select * into strict v from qa334;
begin
 perform public.calculate_bowl_food_total(v.bowls->0->'items');
 raise exception 'Non-POS accepted custom weight';
exception when raise_exception then if sqlerrm <> 'Invalid weight' then raise; end if; end;
end $$;
select order_status,payment_status,total_weight,total_amount,(select count(*) from pos_receipts where order_id=o.id) receipts from orders o where id in (select id from qa334result);
rollback;

begin;
update public.ingredients set stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
create temp table qa334 as select gen_random_uuid() shift_id, gen_random_uuid() ticket,a.id cashier,jsonb_agg(jsonb_build_object('cooking_method','soup','soup_name',s.name,'spice_level','เผ็ดกลาง','items',jsonb_build_array(jsonb_build_object('ingredient_id',i.id,'weight_grams',w)),'sauces','[]'::jsonb) order by w desc) bowls from ingredients i,soups s,auth.users a,unnest(array[235,378]) w where a.email='pos@example.com' and i.name='QA TEST ONLY — ผักทดสอบ' and s.name='QA TEST ONLY — ซุปทดสอบ' group by a.id;
insert into pos_shifts(id,cashier_id,cashier_name,opening_cash) select shift_id,cashier,'QA334',0 from qa334;
grant select on qa334 to authenticated;
create temp table qa334result(id uuid); grant insert on qa334result to authenticated; set local role authenticated;
do $$ declare w int; v qa334%rowtype; r jsonb; begin select * into strict v from qa334; perform set_config('request.jwt.claim.sub',v.cashier::text,true);
foreach w in array array[0,-1,10001] loop
begin perform public.pos_checkout_contact(v.shift_id,gen_random_uuid(),jsonb_set(v.bowls,'{0,items,0,weight_grams}',to_jsonb(w)),'[]'::jsonb,200,153.25,'cash',null,'','');raise exception 'accepted';exception when raise_exception then if sqlerrm not in ('Invalid weight','Invalid ingredient') then raise;end if;end;
end loop; end $$;select 'bounds passed';rollback;
