-- mala-tang-test only. One till, a rejected pickup, an unpaid QR cancellation,
-- and one pickup paid in cash. No external service or persistent payment.
begin;
update public.payment_configuration set promptpay_target=repeat('0',10),qr_enabled=true,cash_enabled=true where id=1;
update public.sales_configuration set online_enabled=true,pos_enabled=true where id=1;
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel in ('pos','takeaway');
do $test$
declare
  manager uuid;
  till uuid;
  kitchen uuid;
  sid uuid;
  product uuid;
  stock numeric;
  line jsonb;
  req jsonb;
  res jsonb;
  qr uuid;
  rejected uuid;
  paid uuid;
  tracked jsonb;
begin
  select user_id into strict manager from public.admin_users where is_active and role='owner' and deleted_at is null limit 1;
  select user_id into strict till from public.admin_users where is_active and role='staff' and permissions->>'collect_pos_payments'='true' and deleted_at is null limit 1;
  select user_id into strict kitchen from public.admin_users where is_active and role='staff' and permissions->>'manage_orders'='true' and deleted_at is null limit 1;
  select id,stock_quantity into strict product,stock from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  line:=jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1));
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"takeaway":true,"require_order_acceptance":true,"promotions_enabled":false}');
  perform set_config('request.jwt.claim.sub',till::text,true);
  set local role authenticated;
  sid:=public.pos_open_shift(100);
  begin
    perform public.pos_open_shift(100);
    raise exception 'Duplicate shift' using errcode='XX000';
  exception when unique_violation then null; end;
  res:=public.pos_checkout_contact(sid,gen_random_uuid(),'[]',line,null,15,'promptpay',null,'','');
  qr:=(res->>'order_id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  reset role;
  if (select stock_quantity from public.products where id=product) is distinct from stock-1 then raise exception 'Missing reservation'; end if;
  set local role authenticated;
  begin
    perform public.pos_cancel_qr_sale(qr,sid,'QA',false);
    raise exception 'Unverified cancel' using errcode='XX000';
  exception when raise_exception then if sqlerrm<>'Permission or bank verification required' then raise; end if; end;
  if public.pos_cancel_qr_sale(qr,sid,'QA',true) is not true then raise exception 'QR cancellation'; end if;
  if public.pos_cancel_qr_sale(qr,sid,'QA',true) is not true then raise exception 'Cancellation replay'; end if;
  reset role;
  if exists(select from public.pos_receipts where order_id=qr)
    or (select stock_quantity from public.products where id=product) is distinct from stock
    or (select count(*) from public.stock_movements where order_id=qr and movement_type='cancel_return')<>1
    then raise exception 'Stock or receipt after cancellation'; end if;
  req:=jsonb_build_object('payment_method','cash','order_service','takeaway','customer_name','QA',
    'bowls','[]'::jsonb,'products',line);
  set local role service_role;
  res:=public.create_customer_order_326(req||jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex')));
  rejected:=(res->>'order_id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.reject_customer_order(rejected,'QA unavailable');
  set local role anon;
  tracked:=public.track_customer_order_326(rejected,res->>'tracking_token');
  if tracked->>'order_status' is distinct from 'cancelled' or tracked->>'cancellation_reason' is distinct from 'QA unavailable'
    then raise exception 'Missing rejection or reason';end if;
  set local role service_role;
  res:=public.create_customer_order_326(req||jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex')));
  paid:=(res->>'order_id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  set local role authenticated;
  perform public.accept_customer_order(paid);
  perform set_config('request.jwt.claim.sub',till::text,true);
  if public.pos_collect_order(paid,sid,20) is not true then raise exception 'Pickup cash';end if;
  begin
    perform public.pos_collect_order(paid,sid,20);
    raise exception 'Duplicate cash' using errcode='XX000';
  exception when raise_exception then if sqlerrm<>'Order not eligible or already paid' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',kitchen::text,true);
  if public.start_paid_order(paid) is not true then raise exception 'Kitchen start'; end if;
  if public.mark_order_ready(paid) is not true then raise exception 'Kitchen ready'; end if;
  if public.complete_paid_order(paid) is not true then raise exception 'Handover'; end if;
  set local role anon;
  tracked:=public.track_customer_order_326(paid,res->>'tracking_token');
  if tracked->>'order_status' is distinct from 'completed' or tracked->>'payment_status' is distinct from 'paid'
    then raise exception 'Final tracking'; end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":false}');
  perform set_config('request.jwt.claim.sub',till::text,true);
  if public.pos_close_shift(sid,115) is not true then raise exception 'Close after POS off';end if;
  reset role;
  if (select count(*) from public.pos_receipts where shift_id=sid)<>1
    or not exists(select from public.pos_receipts where shift_id=sid and order_id=paid and amount=15 and change_amount=5 and cashier_id=till and btrim(cashier_name)<>'')
    or not exists(select from public.pos_shifts where id=sid and closed_at is not null and counted_cash=opening_cash+15)
    or (select stock_quantity from public.products where id=product) is distinct from stock-1
    then raise exception 'Till or movement mismatch';end if;
end $test$;
set constraints all immediate;
select 'one shift, QR cancellation twice, one return, rejection tracked, one receipt, cash 100+15=115' result;
rollback;
