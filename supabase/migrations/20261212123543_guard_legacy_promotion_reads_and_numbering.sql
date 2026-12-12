-- Older public promotion entry points remain callable by existing clients.
-- Apply the same shop, channel, coupon and promotion-type switches.
do $$
declare
  signature regprocedure;
  original text;
  needle text;
  replacement text;
begin
  signature:='public.quote_promotion(text,text,numeric,integer,numeric,text)'::regprocedure;
  original:=pg_get_functiondef(signature);
  needle:='IF NOT FOUND OR NOT v_p.is_active';
  replacement:=$sql$IF NOT FOUND OR NOT v_p.is_active
     OR p_channel IS NULL
     OR NOT coalesce((public.read_shop_features()->>'promotions_enabled')::boolean,false)
     OR NOT coalesce((public.read_shop_features()->>'coupons_enabled')::boolean,false)
     OR NOT coalesce((public.read_shop_features()->>(p_channel||'_enabled'))::boolean,false)
     OR NOT coalesce((public.read_shop_features()->>('promo_'||v_p.promotion_type))::boolean,false)
     OR (v_p.promotion_type='delivery' AND
         (p_channel<>'online' OR NOT coalesce((public.read_shop_features()->>'delivery_enabled')::boolean,false)))$sql$;
  if position(needle in original)=0 then raise exception 'Unexpected legacy quote'; end if;
  execute replace(original,needle,replacement);

  signature:='public.read_active_promotions(text)'::regprocedure;
  original:=pg_get_functiondef(signature);
  needle:='WHERE p.is_active';
  replacement:=$sql$cross join (select public.read_shop_features() flags, now() at time zone 'Asia/Bangkok' local_time) shop
  where p.is_active and p_channel in ('online','pos')
    and (flags->>'promotions_enabled')::boolean
    and (flags->>(p_channel||'_enabled'))::boolean
    and (flags->>('promo_'||p.promotion_type))::boolean
    and (p.promotion_type<>'delivery' or (p_channel='online' and (flags->>'delivery_enabled')::boolean))
    and (coalesce(cardinality(p.weekdays),0)=0 or extract(dow from local_time)::integer=any(p.weekdays))
    and (p.daily_start is null or p.daily_end is null or
      case when p.daily_start<=p.daily_end then local_time::time between p.daily_start and p.daily_end
      else local_time::time>=p.daily_start or local_time::time<=p.daily_end end)$sql$;
  if position(needle in original)=0 then raise exception 'Unexpected promotion list'; end if;
  execute replace(original,needle,replacement);
end $$;

-- Only server order creation and definer POS routines allocate order numbers.
revoke execute on function public.generate_multi_bowl_order_number() from public,anon,authenticated;
revoke all on sequence public.multi_bowl_order_number_seq from public,anon,authenticated;
grant execute on function public.generate_multi_bowl_order_number() to service_role;
grant usage on sequence public.multi_bowl_order_number_seq to service_role;
