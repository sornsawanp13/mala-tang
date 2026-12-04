-- Rehearse the POS payment contract in mala-tang-test. Storage rows are metadata fixtures.
begin;
create temporary table qa_mode_results(mode text, receipt_amount numeric);
do $$
declare owner_id uuid; cashier uuid; shift_id uuid; product uuid; mode text; result jsonb;
  sale uuid; line jsonb; path text; expected numeric; request_key uuid;
begin
  select id into strict owner_id from auth.users where email='owner@example.com';
  select id into strict cashier from auth.users where email='pos@example.com';
  select id into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  update public.shop_settings set promptpay_id='0000000000' where id=1;
  update public.payment_configuration set promptpay_target='0000000000' where id=1; -- isolated placeholder, never encode or transfer funds
  update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='pos';
  perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":true,"qr_enabled":true,"product_sales":true,"product_only":true}');
  select id into shift_id from public.pos_shifts where cashier_id=cashier and closed_at is null;
  if shift_id is null then
    insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(cashier,'QA slip regression',0) returning id into shift_id;
  end if;
  line:=jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1));
  foreach mode in array array['required','optional','none'] loop
    perform set_config('request.jwt.claim.sub',owner_id::text,true);
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('slip_mode',mode));
    perform set_config('request.jwt.claim.sub',cashier::text,true);
    -- Open a QR bill, then close POS and QR before the cashier settles it.
    perform set_config('request.jwt.claim.sub',owner_id::text,true);
    perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":true,"qr_enabled":true}');
    perform set_config('request.jwt.claim.sub',cashier::text,true);
    request_key:=gen_random_uuid();
    result:=public.pos_checkout_contact(shift_id,request_key,'[]',line,null,15,'promptpay',null,'','');
    sale:=(result->>'order_id')::uuid;
    select total_amount into strict expected from public.orders where id=sale and payment_status='pending' and slip_mode_snapshot=mode;
    if exists(select 1 from jsonb_array_elements(public.pos_list_pickup_orders()) b where b->>'id'=sale::text) then
      raise exception 'POS bill listed as online pickup';
    end if;
    if not exists(select 1 from jsonb_array_elements(public.pos_pending_qr_sales(shift_id)) b where b->>'order_id'=sale::text and b->'discount_amount'=result->'discount_amount' and b->'subtotal_amount'=result->'subtotal_amount') then
      raise exception 'Missing recovered bill totals';
    end if;
    if expected<>15 then raise exception 'Unexpected price'; end if;
    perform set_config('request.jwt.claim.sub',owner_id::text,true);
    perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":false,"qr_enabled":false,"cash_enabled":true}');
    perform set_config('request.jwt.claim.sub',cashier::text,true);
    path:=sale::text||'/pos/'||cashier::text||'/'||gen_random_uuid()::text;
    if mode='required' then
      begin
        perform public.pos_confirm_qr_sale(sale,shift_id,true);
        raise exception 'Required slip skipped' using errcode='XX000';
      exception when raise_exception then
        if sqlerrm<>'Order not eligible or already paid' then raise; end if;
      end;
      set local role authenticated;
      insert into storage.objects(bucket_id,name,owner_id) values('payment-slips',path,cashier::text);
      reset role;
      if public.pos_attach_slip(sale,shift_id,path) is not true then raise exception 'Attach failed';end if;
    elsif mode='none' and public.pos_can_upload_slip(path) is true then
      raise exception 'Upload allowed in no-slip mode';
    end if;
    if public.pos_confirm_qr_sale(sale,shift_id,true) is not true then raise exception 'Settlement failed'; end if;
    if public.pos_confirm_qr_sale(sale,shift_id,true) is not true then raise exception 'Replay failed'; end if;
    if (select count(*) from public.pos_receipts where order_id=sale)<>1 then raise exception 'Wrong receipt count'; end if;
    if not exists(select 1 from public.orders where id=sale and payment_status='paid') then raise exception 'Wrong status'; end if;
    insert into qa_mode_results select mode,amount from public.pos_receipts where order_id=sale and method='promptpay' and amount=expected;
  end loop;
  if (select count(*) from qa_mode_results)<>3 then raise exception 'Missing verified receipt';end if;
end $$;
select * from qa_mode_results order by mode;
rollback;
