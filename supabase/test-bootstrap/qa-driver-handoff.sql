-- mala-tang-test only. Delivery assignment, RLS and proof metadata.
-- No image bytes leave the test. Roll back all role and order changes.
begin;
update public.sales_configuration set online_enabled=true,delivery_enabled=true,cod_enabled=true where id=1;
update public.shop_settings set require_delivery_proof=true where id=1;
insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active)
values('QA transfer','[[1,1],[1,2],[2,1]]',20,true);
do $test$
declare
  manager uuid;
  first_actor uuid;
  second_actor uuid;
  product uuid;
  req jsonb;
  res jsonb;
  bill uuid;
  object_path text;
  tracked jsonb;
begin
  select user_id into strict manager from public.admin_users where is_active and role='owner' and deleted_at is null limit 1;
  select user_id into strict first_actor from public.admin_users where is_active and role='staff' and permissions->>'deliver_orders'='true' and deleted_at is null limit 1;
  select user_id into strict second_actor from public.admin_users a where not is_active and not must_change_password
    and username like 'qa%' and role='staff' and deleted_at is null and not exists(select from auth.sessions s where s.user_id=a.user_id) limit 1;
  update public.admin_users set is_active=true,permissions='{"deliver_orders":true,"confirm_delivery_cash":true}' where user_id=second_actor;
  select id into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"assign_driver":true,"zone_limits":true,"charge_delivery":true,"require_order_acceptance":true}');
  req:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
    'payment_method','cod','cod_payment_type','cash','fulfillment_type','delivery','customer_name','QA',
    'customer_phone',repeat('0',10),'delivery_address','QA','delivery_latitude',1.2,'delivery_longitude',1.2,
    'bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1)));
  set local role service_role;
  res:=public.create_customer_order_326(req);
  bill:=(res->>'order_id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  set local role authenticated;
  perform public.accept_customer_order(bill);
  perform public.start_paid_order(bill);
  perform public.mark_order_ready(bill);
  perform public.assign_delivery_staff(bill,first_actor);
  perform set_config('request.jwt.claim.sub',first_actor::text,true);
  if not exists(select from public.orders where id=bill and order_status='ready') then raise exception 'First assignment missing';end if;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.assign_delivery_staff(bill,second_actor);
  perform set_config('request.jwt.claim.sub',first_actor::text,true);
  if public.can_access_delivery_order(bill) or exists(select from public.orders where id=bill) then raise exception 'Former driver still sees order'; end if;
  perform set_config('request.jwt.claim.sub',second_actor::text,true);
  if not exists(select from public.orders where id=bill) then raise exception 'Reassignment missing'; end if;
  perform public.update_driver_status(bill,'delivering');
  perform public.update_driver_status(bill,'arrived');
  perform public.driver_confirm_cash_payment(bill);
  begin
    perform public.complete_driver_order(bill);
    raise exception 'Missing proof allowed' using errcode='XX000';
  exception when raise_exception then if sqlerrm<>'Delivery proof required' then raise;end if;end;
  object_path:=bill::text||'/'||gen_random_uuid()::text||'.jpg';
  insert into storage.objects(bucket_id,name,owner_id) values('delivery-proofs',object_path,second_actor::text);
  perform public.register_delivery_proof(bill,object_path,'QA',1.2,1.2);
  perform public.complete_driver_order(bill);
  perform set_config('request.jwt.claim.sub',first_actor::text,true);
  if exists(select from storage.objects where bucket_id='delivery-proofs' and name=object_path)
    or exists(select from public.delivery_proofs where order_id=bill) then raise exception 'Former driver sees proof'; end if;
  set local role anon;
  tracked:=public.track_customer_order_326(bill,res->>'tracking_token');
  if tracked->>'order_status' is distinct from 'completed' or tracked->>'payment_status' is distinct from 'paid'
    or (tracked->>'total_amount')::numeric is distinct from 35 then raise exception 'Delivery tracking mismatch';end if;
  reset role;
end $test$;
set constraints all immediate;
select 'reassignment, private proof, confirmed COD and customer tracking' result;
rollback;
