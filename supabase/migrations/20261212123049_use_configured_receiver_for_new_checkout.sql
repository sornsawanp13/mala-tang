-- Resolve only new checkout snapshots. Never change a pending or paid bill.
-- Test shop has no configured receiver. Do not seed a destination.
create or replace function public.read_payment_channels()
returns jsonb language sql stable security definer set search_path = '' as $$
 select jsonb_build_object(
   'cash_enabled', c.cash_enabled,
   'qr_enabled', c.qr_enabled and coalesce(nullif(c.promptpay_target,''),s.promptpay_id,'') ~ '^(0[0-9]{9}|[0-9]{13})$',
   'pos_qr_enabled', c.qr_enabled and coalesce(c.promptpay_target,'') ~ '^(0[0-9]{9}|[0-9]{13})$'
 )
 from public.payment_configuration c join public.shop_settings s on s.id=c.id where c.id=1
$$;

-- Modify only the receiver lookup and format checks, retaining existing
-- idempotency, acceptance gates, expiration, permissions and slip handling.
do $$
declare
  fn regprocedure;
  body text;
  format_check text:='^0[0-9]{9}$';
  both_formats text:='^(0[0-9]{9}|[0-9]{13})$';
  old_lookup text:=E'SELECT promptpay_id\n    INTO NEW.promptpay_snapshot\n    FROM public.shop_settings\n    WHERE id = 1;';
  new_lookup text:=$lookup$SELECT coalesce(nullif(c.promptpay_target,''),s.promptpay_id)
    INTO NEW.promptpay_snapshot
    FROM public.shop_settings s JOIN public.payment_configuration c ON c.id=s.id
    WHERE s.id = 1;$lookup$;
begin
  foreach fn in array array[
    'public.set_order_promptpay_snapshot()'::regprocedure,
    'public.set_cod_promptpay_snapshot()'::regprocedure,
    'public.create_order_v5(jsonb)'::regprocedure,
    'public.prepare_accepted_payment(uuid,text)'::regprocedure,
    'public.prepare_cod_payment(uuid,text)'::regprocedure,
    'public.driver_prepare_qr_payment(uuid)'::regprocedure
  ] loop
    body:=replace(pg_get_functiondef(fn),chr(13),'');
    if position(format_check in body)=0 then raise exception 'Unexpected receiver rule in %',fn; end if;
    if fn in ('public.set_order_promptpay_snapshot()'::regprocedure,'public.set_cod_promptpay_snapshot()'::regprocedure) then
      if position(old_lookup in body)=0 then raise exception 'Unexpected receiver lookup in %',fn; end if;
      body:=replace(body,old_lookup,new_lookup);
    end if;
    execute replace(body,format_check,both_formats);
  end loop;
end $$;
