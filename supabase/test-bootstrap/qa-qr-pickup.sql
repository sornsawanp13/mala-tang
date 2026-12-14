-- mala-tang-test only. Synthetic QR and simulated slip metadata, no uploads,
-- bank contacts or real recipients. Roll back all rows and settings.
begin;
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='takeaway';
create temporary table pickup_results (kind text, slip text, net numeric, cost numeric, profit numeric);
do $qa$
declare
  manager uuid; cashier uuid; sid uuid; product uuid; starting numeric; items jsonb; seed jsonb;
  order_ref uuid; ticket uuid; receiver text; rule text; cfg jsonb; row_data jsonb; receipt jsonb;
  business_day date := (now() at time zone 'Asia/Bangkok')::date;
  qr text := '00020101021130470016A0000006770101120115'||repeat('0',15)||'0204TEST53037645802TH6304FABE';
begin
  select user_id into strict manager from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
  select user_id into strict cashier from public.admin_users where role='staff' and is_active and deleted_at is null and permissions->>'collect_pos_payments'='true' limit 1;
  select id,stock_quantity into strict product,starting from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  if starting is null or starting<3 then raise exception 'Insufficient QA stock';end if;
  items:=jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1));
  cfg:=jsonb_build_object('accounts',jsonb_build_array(jsonb_build_object('label','Fixture','bank','QA','code',qr,'target',repeat('0',10))),
    'staticEnabled',true,'dynamicEnabled',true,'apiEnabled',false,'staticIndex',0,'dynamicIndex',0,
    'primary','static','fallback','dynamic');
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),
    '{"online_enabled":true,"pos_enabled":true,"cash_enabled":true,"takeaway":true,"require_order_acceptance":true,
      "product_sales":true,"product_only":true,"promotions_enabled":true,"promo_fixed":true,"show_costs":true,"finance_menu":true,"report_orders":true}');
  update public.shop_settings set opening_hours='{}' where id=1;
  insert into public.inventory_costs(product_id,unit_cost) values(product,3) on conflict(product_id) do update set unit_cost=3;
  insert into public.promotions(name,code,promotion_type,discount_type,discount_value,channel_scope,coupon_required,is_active,starts_at,ends_at)
    values('QA pickup','QA'||substr(md5(gen_random_uuid()::text),1,12),'fixed','fixed',3,'both',false,true,now()-interval '1 hour',now()+interval '1 hour');
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  sid:=public.pos_open_shift(100);
  foreach rule in array array['none','optional','required'] loop
    perform set_config('request.jwt.claim.sub',manager::text,true);
    update public.payment_configuration set qr_profiles=cfg||jsonb_build_object('staticEnabled',rule<>'optional'),qr_enabled=true,slip_mode=rule where id=1;
    receiver:=case when rule='optional' then repeat('0',10) else 'S'||encode(convert_to(qr,'UTF8'),'hex') end;
    ticket:=gen_random_uuid();
    seed:=jsonb_build_object('idempotency_key',ticket,'request_token',encode(extensions.gen_random_bytes(32),'hex'),
      'payment_method','promptpay','order_service','takeaway','customer_name','QA','bowls','[]'::jsonb,'products',items);
    perform set_config('request.jwt.claim.sub','',true);
    set local role service_role;
    order_ref:=(public.create_customer_order_326(seed)->>'order_id')::uuid;
    if order_ref is null or (public.create_customer_order_326(seed)->>'order_id')::uuid is distinct from order_ref then raise exception 'Retry';end if;
    set constraints all immediate;
    set constraints all deferred;
    set local role authenticated;
    perform set_config('request.jwt.claim.sub',manager::text,true);
    if public.accept_customer_order(order_ref) is not true then raise exception 'Acceptance'; end if;
    -- Change current receiver and slip settings before recalling the original order.
    update public.payment_configuration set qr_profiles=cfg||jsonb_build_object('staticEnabled',rule='optional'),
      slip_mode=case when rule='none' then 'required' else 'none' end where id=1;
    perform set_config('request.jwt.claim.sub',cashier::text,true);
    select b into strict row_data from jsonb_array_elements(public.pos_list_pickup_orders()) b where b->>'id'=order_ref::text;
    if row_data->>'slip_mode_snapshot' is distinct from rule or row_data->'has_slip' is distinct from 'false'::jsonb
       or row_data?'slip_url' or row_data->>'promptpay_snapshot' is distinct from receiver or row_data->>'payment_status' is distinct from 'pending'
       or (row_data->>'discount_amount')::numeric is distinct from 3 or (row_data->>'total_amount')::numeric is distinct from 12
       then raise exception 'Pickup metadata mismatch for %',rule;end if;
    if rule='required' then
      begin
        perform public.pos_collect_order(order_ref,sid,null);
        raise exception 'Required slip skipped' using errcode='XX000';
      exception when raise_exception then if sqlerrm<>'Order not eligible or already paid' then raise; end if;end;
      -- Emulate only the state after a successful slip upload in this transaction.
      reset role;
      update public.orders set slip_url='QA/'||ticket::text,payment_status='reviewing',upload_token_hash=null
        where id=order_ref and payment_status='pending';
      set local role authenticated;
      select b into strict row_data from jsonb_array_elements(public.pos_list_pickup_orders()) b where b->>'id'=order_ref::text;
      if row_data->'has_slip' is distinct from 'true'::jsonb or row_data?'slip_url' or row_data->>'payment_status' is distinct from 'reviewing'
        then raise exception 'Slip metadata';end if;
    end if;
    if public.pos_print_receipts(order_ref) is distinct from '[]'::jsonb then raise exception 'Receipt before verification';end if;
    if public.pos_collect_order(order_ref,sid,null) is not true then raise exception 'Verification';end if;
    begin
      perform public.pos_collect_order(order_ref,sid,null);
      raise exception 'Duplicate collection' using errcode='XX000';
    exception when raise_exception then if sqlerrm<>'Order not eligible or already paid' then raise; end if;end;
    receipt:=public.pos_print_receipts(order_ref);
    if jsonb_array_length(receipt) is distinct from 1 or receipt#>>'{0,method}' is distinct from 'promptpay'
       or (receipt#>>'{0,amount}')::numeric is distinct from 12 or (receipt#>>'{0,orders,discount_amount}')::numeric is distinct from 3
       or coalesce(btrim(receipt#>>'{0,cashier_name}'),'')='' then raise exception 'Receipt mismatch';end if;
    perform set_config('request.jwt.claim.sub',manager::text,true);
    if public.review_order_payment(order_ref,true) is not false then raise exception 'Owner duplicate';end if;
    select b into strict row_data from jsonb_array_elements(public.shop_finance_report_327(business_day,business_day)->'orders') b where b->>'id'=order_ref::text;
    if row_data->'costs_ready' is distinct from 'true'::jsonb or (row_data->>'revenue')::numeric is distinct from 12
       or (row_data->>'recorded_cost')::numeric is distinct from 3 or (row_data->>'gross_profit')::numeric is distinct from 9
       then raise exception 'Finance mismatch for %',rule;end if;
    reset role;
    insert into pickup_results values(case when left(receiver,1)='S' then 'static' else 'dynamic' end,rule,
      (row_data->>'revenue')::numeric,(row_data->>'recorded_cost')::numeric,(row_data->>'gross_profit')::numeric);
    set local role authenticated;
  end loop;
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  if public.pos_close_shift(sid,100) is not true then raise exception 'Close shift';end if;
  reset role;
  if (select stock_quantity from public.products where id=product) is distinct from starting-3
    or (select count(*) from public.pos_receipts where shift_id=sid)<>3
    or (select sum(amount) from public.pos_receipts where shift_id=sid) is distinct from 36
    or not exists(select from public.pos_shifts where id=sid and counted_cash=opening_cash and closed_at is not null)
    then raise exception 'Inventory or till mismatch';end if;
end $qa$;
set constraints all immediate;
select * from pickup_results order by slip;
rollback;
