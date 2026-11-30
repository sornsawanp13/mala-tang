-- Promotions are optional: closing them must not block a normal checkout.
DO $migration$
DECLARE def text; old text; replacement text;
BEGIN
  def:=replace(pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure),chr(13)||chr(10),chr(10));
  old:=$before$
      IF v_promotion_code IS NULL THEN
        v_promotion := public.quote_promotion_cart_329(NULL,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      ELSE
        PERFORM 1 FROM public.promotions WHERE upper(code)=upper(v_promotion_code) FOR UPDATE;
        v_promotion := public.quote_promotion_cart_329(v_promotion_code,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      END IF;
$before$;
  replacement:=$after$
      IF v_promotion_code IS NULL AND NOT EXISTS(
        SELECT 1 FROM public.shop_settings WHERE id=1 AND promotions_enabled IS TRUE) THEN
        v_promotion := jsonb_build_object('valid',true,'promotion_id',NULL,'promotion_ids','[]'::jsonb,
          'code',NULL,'discount_amount',0,'gift_retail_amount',0,'gifts','[]'::jsonb,
          'subtotal_amount',v_subtotal,'net_amount',v_subtotal+v_delivery_fee,'applied_promotions','[]'::jsonb);
      ELSIF v_promotion_code IS NULL THEN
        v_promotion := public.quote_promotion_cart_329(NULL,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      ELSE
        PERFORM 1 FROM public.promotions WHERE upper(code)=upper(v_promotion_code) FOR UPDATE;
        v_promotion := public.quote_promotion_cart_329(v_promotion_code,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      END IF;
$after$;
  IF position(old IN def)=0 THEN RAISE EXCEPTION 'Could not safely update optional promotion checkout'; END IF;
  def:=replace(def,old,replacement);
  EXECUTE def;
END
$migration$;
