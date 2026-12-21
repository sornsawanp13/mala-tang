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
update public.shop_settings set require_delivery_proof=true,promotions_enabled=true where id=1;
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
-- Evaluate the installed INSERT predicates without writing Storage metadata.
grant select on qa_delivery to authenticated;
do $$
declare
  restrictions text;
  allows text;
  accepted boolean;
  task uuid;
  driver uuid:=auth.uid();
  actor uuid;
  phase text;
begin
  select id into strict task from qa_delivery;
  select string_agg('('||with_check||')',' AND ') filter(where permissive='RESTRICTIVE'),
         string_agg('('||with_check||')',' OR ') filter(where permissive='PERMISSIVE')
    into restrictions,allows
    from pg_policies where schemaname='storage' and tablename='objects' and cmd='INSERT'
      and policyname in ('shop_staff_file_writes','mala_delivery_proofs_assigned_driver_insert',
                         'mala_delivery_proofs_owner_insert','chat_image_feature_enabled');
  if restrictions is null or allows is null then raise exception 'missing proof policies'; end if;
  foreach phase in array array['delivering','arrived','closed'] loop
    if phase='arrived' then
      perform set_config('request.jwt.claim.sub',driver::text,true);
      perform public.update_driver_status(task,'arrived');
    elsif phase='closed' then
      select id into strict task from public.orders where order_number='MT-000247' and order_status='completed';
    end if;
    for actor in select id from auth.users where email in ('owner@example.com','delivery@example.com','pos@example.com','kitchen@example.com') loop
      perform set_config('request.jwt.claim.sub',actor::text,true);
      set local role authenticated;
      execute 'select ('||restrictions||') and ('||allows||') from (select $1::text as name, $2::text as bucket_id) objects'
        into accepted using task::text||'/'||gen_random_uuid()::text||'.jpg','delivery-proofs';
      if (accepted is true) <> (phase<>'closed' and (actor=driver or public.is_admin())) then
        raise exception 'Proof check failed % %',phase,actor;
      end if;
      reset role;
    end loop;
  end loop;
end $$;
select 'PASS proof policies' as result;
rollback;
