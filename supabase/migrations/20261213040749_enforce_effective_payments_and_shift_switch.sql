-- Check final state after all changes in a settings transaction. The online
-- checkout accepts the legacy receiver, while the POS needs its own target.
create or replace function public.check_shop_payment_availability()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  sales public.sales_configuration%rowtype;
  channels jsonb;
begin
  select * into strict sales from public.sales_configuration where id=1 for share;
  perform 1 from public.payment_configuration where id=1 for share;
  perform 1 from public.shop_settings where id=1 for share;
  channels := public.read_payment_channels();
  if (channels->>'cash_enabled')::boolean is not true then
    if sales.pos_enabled and (channels->>'pos_qr_enabled')::boolean is not true then
      raise exception using errcode='P0332', message='POS ยังรับเงินไม่ได้ กรุณาเปิดเงินสด หรือเปิด QR และตั้งค่าหมายเลขพร้อมเพย์ในเมนูชำระเงิน';
    end if;
    if sales.online_enabled and (channels->>'qr_enabled')::boolean is not true then
      raise exception using errcode='P0332', message='ออนไลน์ยังรับเงินไม่ได้ กรุณาเปิดเงินสด หรือเปิด QR และตั้งค่าหมายเลขพร้อมเพย์ในเมนูชำระเงิน';
    end if;
  end if;
  return null;
end;
$$;

-- The two existing constraint triggers cover the switches. Check edits to
-- either receiver too, including direct updates outside save_shop_features.
create constraint trigger verify_pos_receiver
after update of promptpay_target on public.payment_configuration
deferrable initially deferred for each row
when (old.promptpay_target is distinct from new.promptpay_target)
execute function public.check_shop_payment_availability();

create constraint trigger verify_online_receiver
after update of promptpay_id on public.shop_settings
deferrable initially deferred for each row
when (old.promptpay_id is distinct from new.promptpay_id)
execute function public.check_shop_payment_availability();

-- Serialize a new shift with the owner switch. Closing a shift stays available.
create or replace function public.pos_open_shift(p_cash numeric)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_name text;
begin
  if not coalesce(public.has_permission('collect_pos_payments'),false) then
    raise exception 'Permission denied';
  end if;
  perform 1 from public.sales_configuration where id=1 and pos_enabled for share;
  if not found then
    raise exception using errcode='P0332', message='ร้านปิดระบบ POS อยู่ จึงเปิดกะใหม่ไม่ได้';
  end if;
  if p_cash is null or p_cash < 0 or p_cash > 10000000 or p_cash <> round(p_cash,2) then
    raise exception 'Invalid cash';
  end if;
  select coalesce(nullif(trim(display_name),''),username,'เจ้าของร้าน')
    into v_name from public.admin_users where user_id=auth.uid();
  insert into public.pos_shifts(cashier_id,cashier_name,opening_cash)
    values(auth.uid(),v_name,p_cash) returning id into v_id;
  return v_id;
end;
$$;
