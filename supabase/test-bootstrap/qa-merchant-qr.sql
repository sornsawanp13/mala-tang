-- Isolated mala-tang-test. No external calls. All accounts and transfers here
-- are simulated and every mutation rolls back. No real merchant details.
begin;
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='pos';
insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active)
 values('QA QR','[[1,1],[1,2],[2,1]]',20,true);
create temporary table qr_results(flow text,kind text,total numeric);
do $qa$
declare
 owner_id uuid; cashier uuid; driver uuid; shift_id uuid; ticket uuid; sale uuid;
 product uuid; line jsonb; payload jsonb; res jsonb; mode text; flow text; retry jsonb;
 config jsonb; rev bigint; original uuid; original_receiver text; expected text; total numeric;
 q text:='00020101021130470016A0000006770101120115'||repeat('0',15)||'0204TEST53037645802TH6304FABE';
 a jsonb; b jsonb;
begin
 select user_id into strict owner_id from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
 select user_id into strict cashier from public.admin_users where role='staff' and is_active and deleted_at is null and permissions->>'collect_pos_payments'='true' limit 1;
 select user_id into strict driver from public.admin_users where role='staff' and is_active and deleted_at is null and permissions->>'deliver_orders'='true' limit 1;
 select id into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
 line:=jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1));
 a:=jsonb_build_object('label','A','bank','Fixture A','code',q,'target','');
 b:=jsonb_build_object('label','B','bank','Fixture B','code','','target',repeat('0',10));
 config:=jsonb_build_object('accounts',jsonb_build_array(a,b),'staticEnabled',true,'dynamicEnabled',true,
   'apiEnabled',false,'staticIndex',0,'dynamicIndex',1,'primary','static','fallback','dynamic');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',cashier::text,true);
 if exists(select 1 from public.payment_configuration) then raise exception 'Cashier read profiles';end if;
 update public.payment_configuration set qr_profiles=config where id=1;
 if found then raise exception 'Cashier wrote profiles';end if;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 perform public.save_shop_features(public.read_shop_features(),
   '{"online_enabled":true,"delivery_enabled":true,"cod_enabled":true,"pos_enabled":true,
    "cash_enabled":true,"require_order_acceptance":true,"charge_delivery":true,"zone_limits":true,
    "assign_driver":true,"product_sales":true,"product_only":true,"promotions_enabled":true,"promo_fixed":true}');
 update public.shop_settings set opening_hours='{}' where id=1;
 insert into public.promotions(name,code,promotion_type,discount_type,discount_value,channel_scope,coupon_required,is_active,starts_at,ends_at)
 values('QA discount','QA'||substr(md5(gen_random_uuid()::text),1,12),'fixed','fixed',3,'both',false,true,now()-interval '1 hour',now()+interval '1 hour');
 select qr_revision into strict rev from public.payment_configuration where id=1;
 update public.payment_configuration set qr_profiles=config,qr_enabled=true,slip_mode='none' where id=1 and qr_revision=rev;
 if not found then raise exception 'Owner update failed'; end if;
 update public.payment_configuration set qr_enabled=false where id=1 and qr_revision=rev;
 if found then raise exception 'Stale profile accepted'; end if;
 begin
  update public.payment_configuration set qr_profiles=config||'{"apiEnabled":true}';
  raise exception 'API unlocked' using errcode='XX000';
 exception when raise_exception then null; end;
 begin
  update public.payment_configuration set qr_profiles=jsonb_set(config,'{accounts,0,code}',to_jsonb(q||'x'));
  raise exception 'Invalid QR accepted' using errcode='XX000';
 exception when raise_exception then null; end;
 begin
  update public.payment_configuration set qr_profiles=config||'{"staticEnabled":false,"dynamicEnabled":false}';
  raise exception 'Missing recipient accepted' using errcode='XX000';
 exception when raise_exception then null; end;
 perform set_config('request.jwt.claim.sub',cashier::text,true);
 shift_id:=public.pos_open_shift(0);
 foreach mode in array array['static','fallback','dynamic'] loop
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  if mode='fallback' then
    config:=config||'{"staticEnabled":false}';
  elsif mode='dynamic' then
    config:=jsonb_set(config,'{accounts,1,target}',to_jsonb(repeat('0',13)))||
      '{"primary":"dynamic","fallback":"static","staticEnabled":true}';
  end if;
  update public.payment_configuration set qr_profiles=config where id=1;
  expected:=case mode when 'static' then 'S'||encode(convert_to(q,'UTF8'),'hex') when 'fallback' then repeat('0',10) else repeat('0',13) end;
  if public.read_payment_channels() is distinct from '{"cash_enabled":true,"qr_enabled":true,"pos_qr_enabled":true}'::jsonb then raise exception 'Channels not ready';end if;
  foreach flow in array array['pos','online','cod'] loop
   ticket:=gen_random_uuid();
   total:=case when flow='cod' then 32 else 12 end;
   if flow='pos' then
    perform set_config('request.jwt.claim.sub',cashier::text,true);
    res:=public.pos_checkout_contact(shift_id,ticket,'[]',line,null,15,'promptpay',null,'','');
    retry:=public.pos_checkout_contact(shift_id,ticket,'[]',line,null,15,'promptpay',null,'','');
   else
     reset role;payload:=jsonb_build_object('idempotency_key',ticket,'request_token',encode(extensions.gen_random_bytes(32),'hex'),
      'payment_method','promptpay','customer_name','QA','customer_phone',repeat('0',10),'bowls','[]'::jsonb,'products',line);
    if flow='cod' then payload:=payload||'{"payment_method":"cod","cod_payment_type":"promptpay","fulfillment_type":"delivery","delivery_address":"QA","delivery_latitude":1.2,"delivery_longitude":1.2}';end if;
    perform set_config('request.jwt.claim.sub','',true);
    set local role service_role;
    res:=public.create_customer_order_326(payload);
    retry:=public.create_customer_order_326(payload);
   end if;
   sale:=(res->>'order_id')::uuid;
   if sale is null or (retry->>'order_id')::uuid is distinct from sale then raise exception 'Duplicate %',flow;end if;
   reset role;
   if not exists(select 1 from public.orders where id=sale and promptpay_snapshot=expected and total_amount=total and discount_amount=3 and payment_status='pending') then
    raise exception 'Snapshot, net or pending state % % due %, received %',flow,mode,total,(select total_amount from public.orders where id=sale);
   end if;
   if exists(select 1 from public.pos_receipts where order_id=sale) then raise exception 'Receipt before payment';end if;
   if flow='pos' then
    if res->>'promptpay_id' is distinct from expected or (res->>'total_amount')::numeric is distinct from total then raise exception 'Wrong POS output';end if;
    set local role authenticated;
    begin
     perform public.pos_confirm_qr_sale(sale,shift_id,false);
     raise exception 'Unverified POS accepted' using errcode='XX000';
    exception when raise_exception then null;end;
    if not public.pos_confirm_qr_sale(sale,shift_id,true) or not public.pos_confirm_qr_sale(sale,shift_id,true) then raise exception 'POS confirmation';end if;
    reset role;
    if (select count(*) from public.pos_receipts where order_id=sale and amount=total)<>1 then raise exception 'Wrong receipt count';end if;
   else
    set local role authenticated;
    perform set_config('request.jwt.claim.sub',owner_id::text,true);
    perform public.accept_customer_order(sale);
    if flow='cod' then
     perform public.assign_delivery_staff(sale,driver);
     perform public.start_paid_order(sale);
     perform public.mark_order_ready(sale);
     perform set_config('request.jwt.claim.sub',driver::text,true);
     perform public.update_driver_status(sale,'delivering');
     perform public.update_driver_status(sale,'arrived');
    end if;
    perform set_config('request.jwt.claim.sub','',true);
    set local role anon;
    if flow='cod' then res:=public.prepare_cod_payment(sale,payload->>'request_token');
    else res:=public.prepare_accepted_payment(sale,payload->>'request_token'); end if;
    if res->>'promptpay_id' is distinct from expected or (res->>'total_amount')::numeric is distinct from total then raise exception 'Wrong customer output %',flow;end if;
    reset role;
    if not exists(select from public.orders where id=sale and payment_status='pending') then raise exception 'QR marked paid';end if;
    if original is null then original:=sale;original_receiver:=expected;end if;
    set local role authenticated;
    perform set_config('request.jwt.claim.sub',owner_id::text,true);
    if public.review_order_payment(sale,true) is not true or public.review_order_payment(sale,true) is not false then raise exception 'Repeated online confirmation';end if;
    reset role;
   end if;
   insert into qr_results values(flow,mode,total);
   set local role authenticated;
  end loop;
 end loop;
 reset role;
 if not exists(select from public.orders where id=original and promptpay_snapshot=original_receiver and total_amount=12 and payment_status='paid') then raise exception 'History changed';end if;
 if (select count(*) from qr_results)<>9 then raise exception 'Missing flow'; end if;
end $qa$;
set constraints all immediate;
select flow,count(*) passed,sum(total) net from qr_results group by flow order by flow;
rollback;
