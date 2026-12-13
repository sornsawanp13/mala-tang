-- Only mala-tang-test. New pickup and private conversation roll back together.
begin;
update public.sales_configuration set online_enabled=true where id=1;
update public.checkout_contact_rules set phone_mode='optional', name_mode='optional' where channel='takeaway';
do $test$
declare
  manager uuid;
  product uuid;
  req jsonb;
  res jsonb;
  bill uuid;
  ref text;
  rid uuid;
begin
  select user_id into strict manager from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
  select id into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า';
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"chat_enabled":true,"reviews_enabled":true,"review_reply":true,"require_order_acceptance":true}');
  req:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
    'payment_method','cash','order_service','takeaway','customer_name','QA','bowls','[]'::jsonb,
    'products',jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1)));
  perform set_config('request.jwt.claim.sub','',true);
  set local role service_role;
  res:=public.create_customer_order_326(req);
  bill:=(res->>'order_id')::uuid;
  ref:=res->>'tracking_token';
  set constraints all immediate;
  set constraints all deferred;
  set local role anon;
  if public.send_customer_chat_message(bill,ref,'QA question') is not true then raise exception 'Missing question';end if;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  set local role authenticated;
  if not (public.list_staff_chat_messages(bill) @> '[{"sender_type":"customer","message":"QA question"}]') then raise exception 'Missing incoming chat';end if;
  perform public.send_staff_chat_message(bill,'QA answer');
  perform public.accept_customer_order(bill);
  perform public.confirm_cash_payment(bill);
  perform public.start_paid_order(bill);
  perform public.mark_order_ready(bill);
  perform public.complete_paid_order(bill);
  perform set_config('request.jwt.claim.sub','',true);
  set local role anon;
  if not (public.list_customer_chat_messages(bill,ref) @> '[{"sender_type":"staff","message":"QA answer"}]') then raise exception 'Missing owner answer';end if;
  if public.submit_verified_order_review(bill,ref,5,null,'QA-334-feedback') is not true then raise exception 'Review not recorded';end if;
  begin
    perform public.submit_verified_order_review(bill,ref,3,null,'QA duplicate');
    raise exception 'Second review accepted' using errcode='XX000';
  exception when unique_violation then null;end;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  set local role authenticated;
  select id into strict rid from public.order_reviews where order_id=bill;
  perform public.manage_order_review(rid,'QA reply',false);
  if not (public.list_public_order_reviews() @> '[{"comment":"QA-334-feedback","owner_reply":"QA reply"}]') then raise exception 'Reply missing';end if;
  perform public.manage_order_review(rid,'QA reply',true);
  perform set_config('request.jwt.claim.sub','',true);
  set local role anon;
  if public.list_public_order_reviews() @> '[{"comment":"QA-334-feedback"}]' then raise exception 'Hidden review still visible';end if;
  reset role;
end $test$;
set constraints all immediate;
select 'two-way chat, verified feedback, duplicate refusal, reply and hide' result;
rollback;
