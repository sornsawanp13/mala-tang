-- Run on mala-tang-test only. Synthetic recipients and internal references.
-- No network access or settlement. Never persist a match or an order.
begin;
do $qa$
declare
  actor uuid;
  who text;
  priv text;
  first_order uuid;
  second_order uuid;
  stored text;
  qr text:='00020101021130470016A0000006770101120115'||repeat('0',15)||'0204TEST53037645802TH6304FABE';
  config jsonb;
  table_id oid:='shop_internal.bank_qr_matches'::regclass;
begin
  if not (select relrowsecurity from pg_class where oid=table_id) then raise exception 'Missing RLS'; end if;
  foreach who in array array['anon','authenticated','service_role'] loop
    foreach priv in array array['SELECT','INSERT','UPDATE','DELETE'] loop
      if has_table_privilege(who,table_id,priv) then raise exception 'Unexpected grant % %',who,priv; end if;
    end loop;
  end loop;
  select user_id into strict actor from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"online_enabled":true,"pos_enabled":true,"cash_enabled":true}');
  update public.shop_settings set opening_hours='{}' where id=1;
  config:=jsonb_build_object('accounts',jsonb_build_array(jsonb_build_object('label','QA','bank','QA','code',qr,'target','')),
    'staticEnabled',true,'dynamicEnabled',false,'apiEnabled',false,'staticIndex',0,'dynamicIndex',0,
    'primary','static','fallback','none');
  update public.payment_configuration set qr_profiles=config,qr_enabled=true,slip_mode='none' where id=1;
  if public.read_payment_channels() is distinct from '{"cash_enabled":true,"qr_enabled":true,"pos_qr_enabled":true}'::jsonb then
    raise exception 'Static-only receiver not available';
  end if;
  reset role;
  insert into public.orders(order_number,payment_method,total_amount)
    values('QA-'||substr(gen_random_uuid()::text,1,10),'promptpay',12) returning id,promptpay_snapshot into first_order,stored;
  if stored is distinct from 'S'||encode(convert_to(qr,'UTF8'),'hex') then raise exception 'Static missing'; end if;
  set local role authenticated;
  config:=jsonb_set(config,'{accounts,0,target}',to_jsonb(repeat('0',10)))||
     '{"staticEnabled":false,"dynamicEnabled":true,"primary":"dynamic"}';
  update public.payment_configuration set qr_profiles=config,slip_mode='required' where id=1;
  reset role;
  insert into public.orders(order_number,payment_method,total_amount)
    values('QA-'||substr(gen_random_uuid()::text,1,10),'promptpay',12) returning id into second_order;
  if not exists(select from public.orders where id=first_order and payment_status='pending' and
      promptpay_snapshot=stored and slip_mode_snapshot='none') or
     not exists(select from public.orders where id=second_order and payment_status='pending' and
      promptpay_snapshot=repeat('0',10) and slip_mode_snapshot='required') then raise exception 'Pending bill changed'; end if;
  insert into shop_internal.bank_qr_matches values(first_order,'fixture','ref1',1200,'THB',now());
  begin
    insert into shop_internal.bank_qr_matches values(first_order,'fixture','ref2',1200,'THB',now());
    raise exception 'Second reference for one order';
  exception when unique_violation then null; end;
  begin
    insert into shop_internal.bank_qr_matches values(second_order,'fixture','ref1',1200,'THB',now());
    raise exception 'Duplicate provider transaction';
  exception when unique_violation then null; end;
  if (select count(*) from public.orders where id in (first_order,second_order) and payment_status='pending')<>2 or
     exists(select from public.pos_receipts where order_id in (first_order,second_order)) then
    raise exception 'Unverified settlement';
  end if;
end $qa$;
set constraints all immediate;
select 'PASS' as pending_rotation_and_bank_constraints;
rollback;
