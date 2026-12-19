-- mala-tang-test only. Run with the QA product and the existing static route.
-- Exercise the public RPCs under their normal roles. Do not save or print receivers,
-- tokens, customer data or staff identifiers. Both transactions roll back.
begin;
do $test$
declare
  staff_id uuid; counter_id uuid; item_id uuid; oid uuid; tok text:=encode(extensions.gen_random_bytes(32),'hex');
  order_data jsonb; before_data jsonb; tracked jsonb; pay jsonb; pos jsonb; rule text; stored text; ctx jsonb;
begin
  select user_id into strict staff_id from public.admin_users where is_active and deleted_at is null and role='staff' and permissions->>'manage_orders'='true' limit 1;
  select user_id into strict counter_id from public.admin_users where is_active and deleted_at is null and role='staff' and permissions->>'collect_pos_payments'='true' limit 1;
  select id into strict item_id from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15 and stock_quantity>0;
  select qr_resolved into strict stored from public.payment_configuration where id=1 and qr_enabled;
  if stored is null or left(stored,1)<>'S' then raise exception 'Static route unavailable'; end if;
  set local role service_role;
  order_data:=public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',tok,'order_service','takeaway','fulfillment_type','pickup','payment_method','promptpay','customer_name','QA','customer_phone','','bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',item_id,'quantity',1))));
  oid:=(order_data->>'order_id')::uuid;
  if oid is null then raise exception 'QA checkout failed'; end if;
  set constraints all immediate;
  set constraints all deferred;
  set local role anon;
  before_data:=public.track_customer_order_326(oid,tok);
  if (before_data->>'waiting_for_acceptance')::boolean is not true then raise exception 'not waiting'; end if;
  begin
    perform public.prepare_accepted_payment(oid,tok);
    raise exception 'early prepare was not blocked';
  exception when others then
    if sqlerrm <> 'Payment unavailable' then raise; end if;
  end;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',staff_id::text,true);
  if public.accept_customer_order(oid) is not true then raise exception 'not accepted'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  set local role anon;
  tracked:=public.track_customer_order_326(oid,tok);
  pay:=public.prepare_accepted_payment(oid,tok);
  rule:=public.read_order_slip_mode(oid,tok);
  if (pay->>'promptpay_id') is distinct from stored or (pay->>'upload_token') is distinct from tok or (pay->>'payment_status') is distinct from 'pending' then raise exception 'unexpected receiver/state'; end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',counter_id::text,true);
  select b into strict pos from jsonb_array_elements(public.pos_list_pickup_orders()) b where b->>'id'=oid::text;
  if pos->>'promptpay_snapshot' is distinct from stored or pos->>'total_amount' is distinct from pay->>'total_amount' or pos->>'payment_status' is distinct from 'pending' or pos->>'slip_mode_snapshot' is distinct from rule then raise exception 'pickup mismatch';end if;
  reset role;
  if tracked->>'order_id' is distinct from oid::text or tracked->>'accepted_at' is null
    or tracked->>'payment_status' is distinct from 'pending' or (pay->>'total_amount')::numeric is distinct from 15
    or rule not in ('required','optional','none') or rule is null then raise exception 'unexpected tracking response';end if;
  ctx:=jsonb_build_object('accepted',true,'amount',pay->'total_amount','pending',true,'same_receiver',true,'slip',rule);
  perform set_config('qa.result',ctx::text,true);
end
$test$;
select current_setting('qa.result')::jsonb as test;
rollback;

begin;
do $test$
declare
 uid uuid; sid uuid; pid uuid; receiver text; line jsonb; result jsonb; again jsonb; ticket uuid:=gen_random_uuid();
begin
 select user_id into strict uid from public.admin_users where is_active and deleted_at is null and role='staff' and permissions->>'collect_pos_payments'='true' limit 1;
 select id into strict pid from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15 and stock_quantity>0;
 select qr_resolved into strict receiver from public.payment_configuration where id=1 and qr_enabled;
 if receiver is null or left(receiver,1)<>'S' then raise exception 'static QR unavailable'; end if;
 line:=jsonb_build_array(jsonb_build_object('product_id',pid,'quantity',1));
 select id into sid from public.pos_shifts where cashier_id=uid and closed_at is null limit 1;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',uid::text,true);
 if sid is null then sid:=public.pos_open_shift(0); end if;
 result:=public.pos_checkout_contact(sid,ticket,'[]',line,null,15,'promptpay',null,'','');
 again:=public.pos_checkout_contact(sid,ticket,'[]',line,null,15,'promptpay',null,'','');
 if result->>'order_id' is null or again->>'order_id' is distinct from result->>'order_id'
    or result->>'promptpay_id' is distinct from receiver or result->>'payment_status' is distinct from 'pending'
    or (result->>'total_amount')::numeric is distinct from 15 then raise exception 'unexpected POS snapshot';end if;
 reset role;
 if exists (select from public.pos_receipts where order_id=(result->>'order_id')::uuid) then raise exception 'premature receipt';end if;
 perform set_config('qa.pos',jsonb_build_object('pending',true,'amount',result->'total_amount',
   'same_receiver',true,'same_bill_on_retry',true,'receipt_issued',false)::text,true);
end
$test$;
select current_setting('qa.pos')::jsonb as test;
rollback;
