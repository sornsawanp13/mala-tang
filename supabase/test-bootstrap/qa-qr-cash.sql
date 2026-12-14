-- mala-tang-test. Cash remains usable with a static-only account. Always roll back.
begin;
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='pos';
do $qa$
declare
  cashier uuid; actor uuid; till uuid; cart jsonb; ticket uuid:=gen_random_uuid();
  sale uuid; retry uuid; qr_order uuid; expected text; cfg jsonb;
  qr text:='00020101021130470016A0000006770101120115'||repeat('0',15)||'0204TEST53037645802TH6304FABE';
begin
  select user_id into strict actor from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
  select user_id into strict cashier from public.admin_users where role='staff' and is_active and deleted_at is null and permissions->>'collect_pos_payments'='true' limit 1;
  select jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1)) into strict cart from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":true,"cash_enabled":true,"product_sales":true,"product_only":true,"promotions_enabled":false}');
  cfg:=jsonb_build_object('accounts',jsonb_build_array(jsonb_build_object('label','QA','bank','QA','code',qr,'target','')),
    'staticEnabled',true,'dynamicEnabled',false,'apiEnabled',false,'staticIndex',0,'dynamicIndex',0,
    'primary','static','fallback','none');
  update public.payment_configuration set qr_profiles=cfg,qr_enabled=true,slip_mode='none' where id=1;
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  till:=public.pos_open_shift(0);
  sale:=(public.pos_checkout_contact(till,ticket,'[]',cart,20,15,'cash',null,'','')->>'order_id')::uuid;
  retry:=(public.pos_checkout_contact(till,ticket,'[]',cart,20,15,'cash',null,'','')->>'order_id')::uuid;
  qr_order:=(public.pos_checkout_contact(till,gen_random_uuid(),'[]',cart,null,15,'promptpay',null,'','')->>'order_id')::uuid;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  update public.payment_configuration set qr_enabled=false where id=1;
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  expected:='S'||encode(convert_to(qr,'UTF8'),'hex');
  if not exists(select from jsonb_array_elements(public.pos_pending_qr_sales(till)) b
    where b->>'order_id'=qr_order::text and b->>'promptpay_id'=expected and b->>'payment_status'='pending') then
    raise exception 'Static POS recovery failed';
  end if;
  reset role;
  if sale is null or retry is distinct from sale or
     (select count(*) from public.pos_receipts where order_id=sale and method='cash' and amount=15 and change_amount=5)<>1
     or exists(select from public.pos_receipts where order_id=qr_order) then raise exception 'Cash receipt or change mismatch'; end if;
end $qa$;
set constraints all immediate;
select 'PASS' as cash_change_receipt_and_pending_qr;
rollback;
