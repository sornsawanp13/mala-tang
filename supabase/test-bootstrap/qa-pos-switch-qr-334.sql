-- mala-tang-test only. Expected 2 pending bills, 228.25 total, 0 receipts.
begin;
update public.ingredients set stock_grams=2000 where name='QA TEST ONLY — ผักทดสอบ';
create temp table qa334 as select gen_random_uuid() shift_id, gen_random_uuid() ticket,a.id cashier,jsonb_agg(jsonb_build_object('cooking_method','soup','soup_name',s.name,'spice_level','เผ็ดกลาง','items',jsonb_build_array(jsonb_build_object('ingredient_id',i.id,'weight_grams',w)),'sauces','[]'::jsonb) order by w desc) bowls from ingredients i,soups s,auth.users a,unnest(array[235,378]) w where a.email='pos@example.com' and i.name='QA TEST ONLY — ผักทดสอบ' and s.name='QA TEST ONLY — ซุปทดสอบ' group by a.id;
insert into pos_shifts(id,cashier_id,cashier_name,opening_cash) select shift_id,cashier,'QA334',0 from qa334;
grant select on qa334 to authenticated;
create temp table qa334result(id uuid); grant insert on qa334result to authenticated; set local role authenticated;
do $$ declare v qa334%rowtype; r jsonb; begin select * into strict v from qa334; perform set_config('request.jwt.claim.sub',v.cashier::text,true);
r:=public.pos_checkout_contact(v.shift_id,v.ticket,v.bowls,'[]'::jsonb,null,153.25,'promptpay',null,'','');
if not exists(select 1 from jsonb_array_elements(public.pos_pending_qr_sales(v.shift_id)) b where b->>'checkout_key'=v.ticket::text and b->>'order_id'=r->>'order_id') then raise exception 'no read';end if;
insert into qa334result values ((r->>'order_id')::uuid);
r:=public.pos_checkout_contact(v.shift_id,gen_random_uuid(),jsonb_set(jsonb_build_array(v.bowls->0),'{0,items,0,weight_grams}','300'),'[]'::jsonb,null,75,'promptpay',null,'','');
insert into qa334result values ((r->>'order_id')::uuid);
if jsonb_array_length(public.pos_pending_qr_sales(v.shift_id))<>2 then raise exception 'lost bill';end if;
end $$;
reset role;
select count(distinct o.id) bills,sum(total_amount) total,(select count(*) from pos_receipts where order_id in(select id from qa334result)) receipts from orders o where o.id in(select id from qa334result) and payment_status='pending';
rollback;
