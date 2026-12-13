-- Test shop only. No QR is rendered, no payment is sent, no rows persist.
begin;
select set_config('request.jwt.claim.sub',(
  select user_id::text from public.admin_users where role='owner' and is_active
    and not must_change_password and deleted_at is null limit 1
),true);
update public.shop_settings set promptpay_id='' where id=1;
update public.payment_configuration set promptpay_target='',cash_enabled=true,qr_enabled=true where id=1;
update public.sales_configuration set online_enabled=true,pos_enabled=true where id=1;
set constraints all immediate;
set local role authenticated;
do $$
declare
  sid uuid;
begin
  if not public.is_admin() then raise exception 'Missing test owner'; end if;
  begin
    perform public.save_shop_features(public.read_shop_features(),'{"cash_enabled":false}');
    raise exception 'Both checkouts left without payment';
  exception when sqlstate 'PT400' then null; end;
  sid:=public.pos_open_shift(0);
  if sid is null then raise exception 'Missing shift'; end if;
  perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":false}');
  if public.pos_close_shift(sid,0) is not true then raise exception 'Cannot close existing shift'; end if;
  begin
    perform public.pos_open_shift(0);
    raise exception 'Opened a shift with POS off';
  exception when sqlstate 'PT400' then null; end;
  begin
    update public.payment_configuration set cash_enabled=false where id=1;
    raise exception 'Direct edit left online without payment';
  exception when sqlstate 'PT400' then null; end;
  perform public.save_shop_features(public.read_shop_features(),
    '{"online_enabled":false,"cash_enabled":false,"qr_enabled":false}');
  begin
    perform public.save_shop_features(public.read_shop_features(),'{"pos_enabled":true,"qr_enabled":true}');
    raise exception 'Opened POS without a receiver';
  exception when sqlstate 'PT400' then null; end;
end;
$$;
reset role;
update public.shop_settings set promptpay_id=repeat('0',10) where id=1;
update public.payment_configuration set qr_enabled=true where id=1;
update public.sales_configuration set online_enabled=true where id=1;
do $$
begin
  if (public.read_payment_channels()->>'qr_enabled')::boolean is not true then raise exception 'Legacy online QR unavailable'; end if;
  begin
    update public.shop_settings set promptpay_id='' where id=1;
    raise exception 'Cleared last online receiver';
  exception when sqlstate 'PT400' then null; end;
  begin
    update public.sales_configuration set pos_enabled=true where id=1;
    raise exception 'POS accepted online-only receiver';
  exception when sqlstate 'PT400' then null; end;
  update public.payment_configuration set promptpay_target=repeat('0',13) where id=1;
  update public.sales_configuration set pos_enabled=true where id=1;
  begin
    update public.payment_configuration set promptpay_target='' where id=1;
    raise exception 'Cleared last POS receiver';
  exception when sqlstate 'PT400' then null; end;
end;
$$;
-- A multi-step switch is allowed if its final state is usable.
set constraints all deferred;
update public.payment_configuration set promptpay_target='' where id=1;
update public.payment_configuration set cash_enabled=true where id=1;
set constraints all immediate;
select 'checked' as shift_lifecycle, 'checked' as payment_switches, 'checked' as receiver_edits;
rollback;
