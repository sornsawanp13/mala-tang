-- Test only: mala-tang-test; requires the isolated QA fixtures.
begin;

do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;

-- Exercise polygon routing independently of the distance rate feature.
update public.delivery_distance_rates set enabled=false where id=1;
update public.sales_configuration set cod_enabled=true,delivery_enabled=true,charge_delivery=true,zone_limits=true,assign_driver=true where id=1;
update public.sales_configuration set coupons_enabled=true where id=1;
update public.shop_settings set require_delivery_proof=false,promotions_enabled=true where id=1;
insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active) values ('QA COD','[[13.7,100.4],[13.8,100.4],[13.8,100.6],[13.7,100.6]]',20,true);
insert into public.promotions(name,code,promotion_type,discount_type,discount_value,delivery_discount,coupon_required,is_active,channel_scope) values('QA delivery','QACOD5','delivery','fixed',5,5,true,true,'online');
create temp table qa_delivery as select (public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),'payment_method','cod','cod_payment_type','cash','fulfillment_type','delivery','customer_name','QA COD','customer_phone','0800000000','delivery_address','QA อาคารทดสอบ','delivery_latitude',13.75,'delivery_longitude',100.5,'promotion_code','QACOD5','bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1))))->>'order_id')::uuid id from public.products where name='QA TEST ONLY — น้ำเปล่า';
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
update public.orders set accepted_by=auth.uid(),accepted_at=now() where id in(select id from qa_delivery);
update public.orders set order_status='preparing' where id in(select id from qa_delivery);
update public.orders set order_status='ready' where id in(select id from qa_delivery);
select public.assign_delivery_staff(id,(select id from auth.users where email='delivery@example.com')) from qa_delivery;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='delivery@example.com'),true);
select public.update_driver_status(id,'delivering') from qa_delivery;
select public.update_driver_status(id,'arrived') from qa_delivery;
do $$ begin
  perform public.driver_confirm_cash_payment(id) from qa_delivery;
  raise exception 'Expected role restriction';
exception when raise_exception then if sqlerrm <> 'Cash permission required' then raise; end if; end $$;
update public.admin_users set permissions=permissions||'{"confirm_delivery_cash":true}'::jsonb where user_id=auth.uid();
select public.driver_confirm_cash_payment(id) from qa_delivery;
do $$ begin
  perform public.driver_confirm_cash_payment(id) from qa_delivery;
  raise exception 'Expected duplicate payment rejection';
exception when raise_exception then if sqlerrm <> 'Cash payment unavailable' then raise; end if; end $$;
update public.shop_settings set require_delivery_proof=true where id=1;
do $$ begin perform public.complete_driver_order(id) from qa_delivery;
raise exception 'Missing evidence accepted'; exception when raise_exception then if sqlerrm <> 'Delivery proof required' then raise; end if; end $$;
update public.shop_settings set require_delivery_proof=false where id=1;
select public.complete_driver_order(id) from qa_delivery;
do $$begin if (select count(*) from public.orders join qa_delivery using(id) where payment_status='paid' and order_status='completed' and delivery_fee_amount=20 and discount_amount=5 and total_amount=30)<>1 then raise exception 'Delivery reconciliation failed'; end if; end$$;
select total_amount,order_status,payment_status from public.orders join qa_delivery using(id);
rollback;
