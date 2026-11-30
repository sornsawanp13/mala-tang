-- Return complete totals when no automatic promotion applies.
CREATE OR REPLACE FUNCTION public.quote_promotion_cart_329(
  p_code text,
  p_channel text,
  p_subtotal numeric,
  p_weight_grams integer,
  p_delivery_fee numeric,
  p_customer_phone text,
  p_products jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_p public.promotions%ROWTYPE;
  v_found boolean := false;
  v_promotions_enabled boolean;
  v_now time := (now() AT TIME ZONE 'Asia/Bangkok')::time;
  v_weekday integer := extract(dow FROM now() AT TIME ZONE 'Asia/Bangkok')::integer;
  v_used integer := 0;
  v_customer_used integer := 0;
  v_customer_hash text;
  v_target_amount numeric := 0;
  v_target_qty integer := 0;
  v_bundle_count integer := 0;
  v_gift_qty integer := 0;
  v_gift_price numeric := 0;
  v_amount numeric := 0;
  v_gifts jsonb := '[]'::jsonb;
  v_message text;
BEGIN
  IF p_channel NOT IN ('online','pos') OR p_subtotal < 0 OR p_delivery_fee < 0
     OR p_weight_grams < 0 OR jsonb_typeof(coalesce(p_products,'[]'::jsonb)) <> 'array'
     OR jsonb_array_length(coalesce(p_products,'[]'::jsonb)) > 100 THEN
    RAISE EXCEPTION 'Invalid promotion quote';
  END IF;
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(p_products,'[]'::jsonb)) x
    WHERE coalesce(x->>'product_id','') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      OR coalesce(x->>'quantity','') !~ '^[1-9][0-9]{0,3}$'
  ) THEN RAISE EXCEPTION 'Invalid promotion cart'; END IF;

  SELECT promotions_enabled INTO v_promotions_enabled
  FROM public.shop_settings WHERE id=1;
  IF v_promotions_enabled IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('valid',false,'message','ร้านปิดโปรโมชั่น');
  END IF;

  IF nullif(btrim(coalesce(p_code,'')),'') IS NULL THEN
    SELECT * INTO v_p FROM public.promotions p
    WHERE p.is_active AND p.coupon_required=false
      AND (p.starts_at IS NULL OR p.starts_at<=now())
      AND (p.ends_at IS NULL OR p.ends_at>now())
      AND p.channel_scope IN ('both',p_channel)
    ORDER BY p.discount_value DESC,p.id LIMIT 1;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('valid',true,'promotion_id',null,'code',null,
        'discount_amount',0,'gift_retail_amount',0,'gifts','[]'::jsonb,
        'subtotal_amount',round(p_subtotal,2),'net_amount',round(p_subtotal+p_delivery_fee,2));
    END IF;
  ELSE
    SELECT * INTO v_p FROM public.promotions p
    WHERE upper(p.code)=upper(btrim(p_code));
    IF NOT FOUND THEN RETURN jsonb_build_object('valid',false,'message','ไม่พบรหัสโปรโมชั่น'); END IF;
  END IF;
  -- Serialize the usage-limit check with all checkouts for this promotion.
  PERFORM 1 FROM public.promotions WHERE id=v_p.id FOR UPDATE;
  SELECT * INTO v_p FROM public.promotions WHERE id=v_p.id;
  v_found:=true;

  IF NOT v_p.is_active OR coalesce(v_p.starts_at,now())>now()
     OR (v_p.ends_at IS NOT NULL AND v_p.ends_at<=now())
     OR v_p.channel_scope NOT IN ('both',p_channel) THEN
    RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นปิดอยู่ หมดอายุ หรือใช้กับช่องทางนี้ไม่ได้');
  END IF;
  IF p_subtotal<v_p.minimum_amount OR p_weight_grams<v_p.minimum_weight_grams THEN
    RETURN jsonb_build_object('valid',false,'message','ยอดซื้อหรือน้ำหนักยังไม่ถึงเงื่อนไข');
  END IF;
  IF cardinality(v_p.weekdays)>0 AND NOT v_weekday=ANY(v_p.weekdays) THEN
    RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นใช้ได้เฉพาะวันที่กำหนด');
  END IF;
  IF v_p.daily_start IS NOT NULL AND v_p.daily_end IS NOT NULL
     AND NOT (CASE WHEN v_p.daily_start<=v_p.daily_end
       THEN v_now BETWEEN v_p.daily_start AND v_p.daily_end
       ELSE v_now>=v_p.daily_start OR v_now<=v_p.daily_end END) THEN
    RETURN jsonb_build_object('valid',false,'message','ยังไม่อยู่ในช่วงเวลาโปรโมชั่น');
  END IF;

  SELECT count(*) INTO v_used FROM public.promotion_redemptions WHERE promotion_id=v_p.id;
  IF v_p.usage_limit IS NOT NULL AND v_used>=v_p.usage_limit THEN
    RETURN jsonb_build_object('valid',false,'message','สิทธิ์โปรโมชั่นหมดแล้ว');
  END IF;
  IF v_p.usage_limit_per_customer IS NOT NULL THEN
    IF nullif(btrim(coalesce(p_customer_phone,'')),'') IS NULL THEN
      RETURN jsonb_build_object('valid',false,'message','กรุณาระบุเบอร์โทรเพื่อใช้คูปอง');
    END IF;
    v_customer_hash:=encode(extensions.digest(regexp_replace(p_customer_phone,'[^0-9]','','g'),'sha256'),'hex');
    SELECT count(*) INTO v_customer_used FROM public.promotion_redemptions
    WHERE promotion_id=v_p.id AND customer_key_hash=v_customer_hash;
    IF v_customer_used>=v_p.usage_limit_per_customer THEN
      RETURN jsonb_build_object('valid',false,'message','ใช้สิทธิ์คูปองครบแล้ว');
    END IF;
  END IF;

  SELECT coalesce(sum(pr.price*(x.value->>'quantity')::integer),0),
         coalesce(sum((x.value->>'quantity')::integer),0)::integer
  INTO v_target_amount,v_target_qty
  FROM jsonb_array_elements(coalesce(p_products,'[]'::jsonb)) x(value)
  JOIN public.products pr ON pr.id=(x.value->>'product_id')::uuid AND pr.is_available
  WHERE (cardinality(v_p.target_product_ids)=0 OR pr.id=ANY(v_p.target_product_ids))
    AND (cardinality(v_p.target_category_ids)=0 OR pr.category_id=ANY(v_p.target_category_ids));

  CASE v_p.promotion_type
    WHEN 'percent' THEN
      v_amount:=CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END;
    WHEN 'fixed' THEN v_amount:=v_p.discount_value;
    WHEN 'minimum_amount' THEN
      v_amount:=CASE WHEN p_subtotal>=v_p.minimum_amount
        THEN CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END ELSE 0 END;
    WHEN 'minimum_weight' THEN
      v_amount:=CASE WHEN p_weight_grams>=v_p.minimum_weight_grams
        THEN CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END ELSE 0 END;
    WHEN 'schedule' THEN
      v_amount:=CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END;
    WHEN 'product' THEN
      IF cardinality(v_p.target_product_ids)=0 THEN RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นยังไม่ได้กำหนดสินค้า'); END IF;
      v_amount:=CASE WHEN v_p.discount_type='percent' THEN v_target_amount*v_p.discount_value/100 ELSE v_p.discount_value END;
    WHEN 'category' THEN
      IF cardinality(v_p.target_category_ids)=0 THEN RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นยังไม่ได้กำหนดหมวดหมู่'); END IF;
      v_amount:=CASE WHEN v_p.discount_type='percent' THEN v_target_amount*v_p.discount_value/100 ELSE v_p.discount_value END;
    WHEN 'bundle' THEN
      IF v_p.bundle_price IS NULL OR v_p.buy_quantity IS NULL OR v_p.buy_quantity<1 OR v_target_qty<v_p.buy_quantity THEN
        RETURN jsonb_build_object('valid',false,'message','สินค้าในชุดยังไม่ครบ');
      END IF;
      v_bundle_count:=floor(v_target_qty/v_p.buy_quantity)::integer;
      v_amount:=greatest(0,v_target_amount-v_bundle_count*v_p.bundle_price);
    WHEN 'buy_x_get_y' THEN
      IF v_p.buy_quantity IS NULL OR v_p.buy_quantity<1 OR v_p.reward_quantity IS NULL
         OR v_p.reward_quantity<1 OR v_p.reward_product_id IS NULL OR v_target_qty<v_p.buy_quantity THEN
        RETURN jsonb_build_object('valid',false,'message','สินค้าไม่ครบตามเงื่อนไขซื้อ X แถม Y');
      END IF;
      v_gift_qty:=floor(v_target_qty/v_p.buy_quantity)::integer*v_p.reward_quantity;
      SELECT price, is_available INTO v_gift_price, v_found FROM public.products WHERE id=v_p.reward_product_id FOR SHARE;
      IF NOT coalesce(v_found,false) OR v_gift_qty<1 THEN
        RETURN jsonb_build_object('valid',false,'message','สินค้าแถมปิดขายหรือไม่พร้อม');
      END IF;
      v_gift_price:=coalesce(v_gift_price,0)*v_gift_qty;
      v_amount:=v_gift_price;
      v_gifts:=jsonb_build_array(jsonb_build_object('product_id',v_p.reward_product_id,'quantity',v_gift_qty,'retail_amount',round(v_gift_price,2)));
    WHEN 'delivery' THEN
      IF p_delivery_fee<=0 THEN RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นนี้ใช้ได้เมื่อเลือกจัดส่ง'); END IF;
      v_amount:=CASE WHEN v_p.delivery_free THEN p_delivery_fee ELSE least(coalesce(v_p.delivery_discount,v_p.discount_value),p_delivery_fee) END;
    ELSE
      RETURN jsonb_build_object('valid',false,'message','รูปแบบโปรโมชั่นไม่รองรับ');
  END CASE;

  IF v_p.promotion_type<>'buy_x_get_y' AND v_p.maximum_discount IS NOT NULL THEN
    v_amount:=least(v_amount,v_p.maximum_discount);
  END IF;
  IF v_p.promotion_type='delivery' THEN v_amount:=least(v_amount,p_delivery_fee);
  ELSIF v_p.promotion_type='buy_x_get_y' THEN v_amount:=least(v_amount,p_subtotal+v_gift_price);
  ELSE v_amount:=least(v_amount,p_subtotal);
  END IF;
  v_amount:=round(greatest(v_amount,0),2);
  RETURN jsonb_build_object(
    'valid',true,'promotion_id',v_p.id,'code',v_p.code,'name',v_p.name,
    'promotion_type',v_p.promotion_type,'discount_amount',v_amount,
    'gift_retail_amount',CASE WHEN v_p.promotion_type='buy_x_get_y' THEN v_gift_price ELSE 0 END,
    'gifts',v_gifts,'stackable',v_p.stackable,'subtotal_amount',round(p_subtotal+
       CASE WHEN v_p.promotion_type='buy_x_get_y' THEN v_gift_price ELSE 0 END,2),
    'net_amount',round(greatest(0,p_subtotal+p_delivery_fee+
       CASE WHEN v_p.promotion_type='buy_x_get_y' THEN v_gift_price ELSE 0 END-v_amount),2)
  );
END;
$function$;
