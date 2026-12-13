-- A transaction may run a POS checkout and a customer checkout back to back.
-- Save the caller context and restore it on success. Exceptions roll back
-- transaction-local settings together with the failed statement.
do $patch$
declare
  fn regprocedure:='public.pos_create_sale_329(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text)'::regprocedure;
  original text:=pg_get_functiondef(fn);
  body text;
begin
  if position('v_result jsonb;' in original)=0 or position('RETURN v_result||' in original)=0
    or position('prior_promo_mode' in original)>0 then raise exception 'Unexpected POS function'; end if;
  body:=replace(original,'v_result jsonb;', $decl$v_result jsonb;
  prior_promo_mode text:=current_setting('mala.promotion_mode',true);
  prior_promo_code text:=current_setting('mala.promotion_code',true);
  prior_promo_channel text:=current_setting('mala.promotion_channel',true);$decl$);
  body:=replace(body,'RETURN v_result||',$restore$PERFORM set_config('mala.promotion_mode',coalesce(prior_promo_mode,''),true),
    set_config('mala.promotion_code',coalesce(prior_promo_code,''),true),
    set_config('mala.promotion_channel',coalesce(prior_promo_channel,''),true);
  RETURN v_result||$restore$);
  execute body;
end $patch$;

create or replace function public.pos_checkout_contact(p_shift uuid,p_key uuid,p_bowls jsonb,p_products jsonb,
  p_received numeric,p_expected_total numeric,p_payment_method text,p_promotion_code text,p_name text,p_phone text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  previous_name text:=current_setting('mala.checkout_name',true);
  previous_phone text:=current_setting('mala.checkout_phone',true);
  result jsonb;
begin
  perform set_config('mala.checkout_name',coalesce(btrim(p_name),''),true),
          set_config('mala.checkout_phone',coalesce(btrim(p_phone),''),true);
  result:=public.pos_create_sale_329(p_shift,p_key,p_bowls,p_products,p_received,p_expected_total,p_payment_method,p_promotion_code);
  perform set_config('mala.checkout_name',coalesce(previous_name,''),true),
          set_config('mala.checkout_phone',coalesce(previous_phone,''),true);
  return result;
end $$;
