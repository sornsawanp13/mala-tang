-- Avoid showing a live discount on disabled channels. Keep existing
-- redemption accounting and order snapshots independent of new quotes.
do $$
declare
  body text:=pg_get_functiondef('public.quote_promotion_single_329(text,text,numeric,integer,numeric,text,jsonb)'::regprocedure);
  needle text:='SELECT promotions_enabled INTO v_promotions_enabled';
  guard text:=$sql$if p_channel is null or not coalesce((public.read_shop_features()->>(p_channel||'_enabled'))::boolean,false) then
    return jsonb_build_object('valid',false,'message','ร้านปิดช่องทางขายนี้');
  end if;
  SELECT promotions_enabled INTO v_promotions_enabled$sql$;
  active text:='AND p.channel_scope IN (''both'',p_channel)';
  channel text:=$sql$AND p.channel_scope IN ('both',p_channel)
      AND (p.promotion_type<>'delivery' OR (p_channel='online' AND p_delivery_fee>0
           AND (public.read_shop_features()->>'delivery_enabled')::boolean))
      AND (coalesce(cardinality(p.weekdays),0)=0 OR v_weekday=ANY(p.weekdays))
      AND (p.daily_start IS NULL OR p.daily_end IS NULL OR
        CASE WHEN p.daily_start<=p.daily_end THEN v_now BETWEEN p.daily_start AND p.daily_end
             ELSE v_now>=p.daily_start OR v_now<=p.daily_end END)$sql$;
  code text:='AND upper(p.code)=upper(btrim(p_code))';
begin
  if position(needle in body)=0 or position(active in body)=0 or position(code in body)=0 then
    raise exception 'Unexpected single quote structure';
  end if;
  body:=replace(body,needle,guard);
  body:=replace(body,active,channel);
  body:=replace(body,code,code||$sql$
      AND (p.promotion_type<>'delivery' OR (p_channel='online' AND (public.read_shop_features()->>'delivery_enabled')::boolean))$sql$);
  execute body;
end $$;
