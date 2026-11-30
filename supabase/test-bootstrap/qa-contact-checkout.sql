-- mala-tang-test only. Cross product of six independent settings.
begin;
update public.sales_configuration set product_sales=true,product_only=true,pos_enabled=true where id=1;
update public.shop_settings set promotions_enabled=false where id=1;
do $qa$
declare channel_arg text; nm text; pm text; cart jsonb; shift_id uuid; key_id uuid;
name_arg text; phone_arg text; payload jsonb; sale jsonb; retried jsonb; oid uuid;
cashier uuid; count_cases integer:=0;
begin
select id into strict cashier from auth.users where email='pos@example.com';
perform set_config('request.jwt.claim.sub',cashier::text,true);
select id into shift_id from public.pos_shifts where cashier_id=cashier and closed_at is null limit 1;
if shift_id is null then insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(cashier,'QA contact',0) returning id into shift_id;end if;
select jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1)) into strict cart from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
foreach channel_arg in array array['dine_in','takeaway','pos'] loop
 foreach nm in array array['hidden','optional','required'] loop
 foreach pm in array array['hidden','optional','required'] loop
 update public.checkout_contact_rules set name_mode=nm,phone_mode=pm where channel=channel_arg;
 name_arg:=case when nm='required' then 'QA contact' else '' end;
 phone_arg:=case when pm='required' then '0800000000' else '' end;
 key_id:=gen_random_uuid();
 if channel_arg='pos' then
 sale:=public.pos_checkout_contact(shift_id,key_id,'[]',cart,20,15,'cash',null,name_arg,phone_arg);
 retried:=public.pos_checkout_contact(shift_id,key_id,'[]',cart,20,15,'cash',null,name_arg,phone_arg);
 else
 payload:=jsonb_build_object('idempotency_key',key_id,'request_token',replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),'payment_method','cash','order_service',channel_arg,'customer_name',name_arg,'customer_phone',phone_arg,'bowls','[]'::jsonb,'products',cart);
 sale:=public.create_customer_order_326(payload);
 retried:=public.create_customer_order_326(payload);
 end if;
 oid:=(sale->>'order_id')::uuid;
 if retried->>'order_id' is distinct from oid::text or not exists(select 1 from public.orders
 where id=oid and order_service=channel_arg and total_amount=15 and coalesce(customer_name,'')=name_arg and coalesce(customer_phone,'')=phone_arg)
 then raise exception 'Contact/amount mismatch: % % %',channel_arg,nm,pm;end if;
 if channel_arg='pos' and (select count(*) from public.pos_receipts where order_id=oid and amount=15 and change_amount=5)<>1 then raise exception 'Receipt mismatch';end if;
 count_cases:=count_cases+1;
 end loop;end loop;
end loop;
if count_cases<>27 then raise exception 'Missing cases';end if;
end $qa$;
select 'passed' as checkout_27_contact_pairs_and_retries;
rollback;
begin;
update public.checkout_contact_rules set name_mode='required',phone_mode='hidden' where channel='takeaway';
do $$declare key_id uuid:=gen_random_uuid();payload jsonb;begin
select jsonb_build_object('idempotency_key',key_id,'request_token',repeat('b',64),'payment_method','cash','bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1))) into strict payload from public.products where name='QA TEST ONLY — น้ำเปล่า';
begin perform public.create_customer_order_326(payload);raise exception 'Missing name accepted';exception when sqlstate 'P0326' then if sqlerrm<>'กรุณากรอกชื่อ' then raise;end if;end;
begin perform public.create_customer_order_326(payload||'{"customer_name":"QA","customer_phone":"0800000000"}');raise exception 'Hidden phone persisted';exception when sqlstate 'P0326' then if sqlerrm<>'ตั้งค่าช่องข้อมูลเปลี่ยนแล้ว กรุณาตรวจสอบอีกครั้ง' then raise;end if;end;
if exists(select 1 from public.orders where idempotency_key=key_id) then raise exception 'Rejected order persisted';end if;
end $$;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='pos@example.com'),true);
set local role authenticated;
do $$begin update public.checkout_contact_rules set name_mode='optional' where channel='pos';if found then raise exception 'POS changed owner settings';end if;end $$;
reset role;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
set local role authenticated;
do $$begin update public.checkout_contact_rules set phone_mode='required' where channel='pos';if not found then raise exception 'Owner save failed';end if;end $$;
select 'passed' as restrictions;
rollback;