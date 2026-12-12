-- Isolated test project. Dummy strings only, no QR generation, no settlement.
begin;
do $$
declare
  manager uuid;
  cashier uuid;
  product uuid;
  receiver text;
  line jsonb;
  payload jsonb;
  result jsonb;
  bill uuid;
  original uuid;
  shift_id uuid;
  channel text;
begin
  select id into strict manager from auth.users where email='owner@example.com';
  select id into strict cashier from auth.users where email='pos@example.com';
  select id into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  line:=jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1));
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),
    '{"require_order_acceptance":false,"pos_enabled":true,"qr_enabled":true,"delivery_enabled":true,"cod_enabled":true,"cash_enabled":true,"zone_limits":false,"product_sales":true,"product_only":true}');
  update public.shop_settings set promptpay_id=null where id=1;
  update public.payment_configuration set promptpay_target='' where id=1;
  if public.read_payment_channels() is distinct from '{"cash_enabled":true,"qr_enabled":false,"pos_qr_enabled":false}'::jsonb then
    raise exception 'Missing receiver must disable QR'; end if;
  update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where checkout_contact_rules.channel='pos';
  insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(cashier,'QA QR',0) returning id into shift_id;
  foreach receiver in array array['0000000000','0000000000000'] loop
    perform set_config('request.jwt.claim.sub',manager::text,true);
    set local role authenticated;
    update public.payment_configuration set promptpay_target=receiver where id=1;
    if not found then raise exception 'Owner write failed'; end if;
    reset role;
    if public.read_payment_channels() is distinct from '{"cash_enabled":true,"qr_enabled":true,"pos_qr_enabled":true}'::jsonb then
      raise exception 'Receiver not detected'; end if;
    foreach channel in array array['online','cod','pos'] loop
      if channel='pos' then
        perform set_config('request.jwt.claim.sub',cashier::text,true);
        result:=public.pos_checkout_contact(shift_id,gen_random_uuid(),'[]',line,null,15,'promptpay',null,'','');
      else
        payload:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
          'payment_method','promptpay','customer_name','QA QR','customer_phone','0800000000','bowls','[]'::jsonb,'products',line);
        if channel='cod' then
          payload:=payload||'{"payment_method":"cod","cod_payment_type":"promptpay","fulfillment_type":"delivery","delivery_address":"QA","delivery_latitude":13.75,"delivery_longitude":100.5}'::jsonb;
        end if;
        result:=public.create_customer_order_326(payload);
      end if;
      bill:=(result->>'order_id')::uuid;
      if not exists(select from public.orders where id=bill and promptpay_snapshot=receiver and payment_status='pending') then
        raise exception 'Receiver not captured for %',channel;
      end if;
      if channel='online' then
        if public.prepare_accepted_payment(bill,payload->>'request_token')->>'promptpay_id' is distinct from receiver then
          raise exception 'Online preparation failed'; end if;
        original:=coalesce(original,bill);
      end if;
    end loop;
  end loop;
  if not exists(select from public.orders where id=original and promptpay_snapshot='0000000000') then
    raise exception 'Existing receiver changed'; end if;
end $$;
set constraints all immediate;
select 'PASS receiver snapshots' as result;
rollback;
