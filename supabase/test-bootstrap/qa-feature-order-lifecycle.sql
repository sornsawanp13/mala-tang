-- Run only in mala-tang-test. Exercise deferred guards at the API commit boundary.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel in ('takeaway','dine_in');
do $$
declare payload jsonb; original jsonb; replay jsonb; blocked_count int:=0; channel text; base jsonb;
begin
 select jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',repeat('b',64),'payment_method','cash','order_service','takeaway','customer_name','QA feature guard','bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1))) into strict payload from public.products where name='QA TEST ONLY — น้ำเปล่า';
 base:=public.read_shop_features();
 original:=public.create_customer_order_326(payload);
 set constraints check_new_order_features immediate;
 set constraints check_new_order_features deferred;
 perform public.save_shop_features(base,'{"online_enabled":false}');
 replay:=public.create_customer_order_326(payload);
 if original->>'order_id' is null or original->>'order_id' is distinct from replay->>'order_id' then raise exception 'Lost original order';end if;
 perform public.accept_customer_order((original->>'order_id')::uuid);
 perform public.confirm_cash_payment((original->>'order_id')::uuid);
 if not exists(select 1 from public.orders where id=(original->>'order_id')::uuid and payment_status='paid') then raise exception 'Existing payment blocked';end if;
 foreach channel in array array['online_enabled','takeaway','dine_in'] loop
  perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('online_enabled',true)||jsonb_build_object(channel,false));
  begin
   perform public.create_customer_order_326(payload||jsonb_build_object('idempotency_key',gen_random_uuid(),'order_service',case when channel='dine_in' then 'dine_in' else 'takeaway' end));
   set constraints check_new_order_features immediate;
   raise exception 'Closed channel accepted' using errcode='XX000';
  exception when raise_exception then
   if sqlerrm<>'ร้านปิดรับออเดอร์ช่องทางนี้' then raise;end if;
   blocked_count:=blocked_count+1;
  end;
  perform public.save_shop_features(public.read_shop_features(),base);
 end loop;
 if blocked_count<>3 then raise exception 'Incomplete channel test';end if;
end $$;
select 'passed: three closed channels, same-key retry, payment of original bill' result;
rollback;
