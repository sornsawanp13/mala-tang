-- Allow an owner-controlled automatic promotion plus explicit coupons, with per-promotion redemption history.
-- Existing promotion, order, and sales data is preserved; new order metadata has safe empty defaults.
ALTER TABLE public.shop_settings
  ADD COLUMN IF NOT EXISTS promotion_stacking_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS promotion_ids_329 uuid[] NOT NULL DEFAULT '{}'::uuid[],
  ADD COLUMN IF NOT EXISTS promotion_applications_329 jsonb NOT NULL DEFAULT '[]'::jsonb;

ALTER FUNCTION public.quote_promotion_cart_329(text,text,numeric,integer,numeric,text,jsonb)
  RENAME TO quote_promotion_single_329;
REVOKE ALL ON FUNCTION public.quote_promotion_single_329(text,text,numeric,integer,numeric,text,jsonb)
  FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.quote_promotion_cart_329(
  p_code text,p_channel text,p_subtotal numeric,p_weight_grams integer,
  p_delivery_fee numeric,p_customer_phone text,p_products jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_codes text[] := ARRAY[]::text[];
  v_applied jsonb := '[]'::jsonb;
  v_gifts jsonb := '[]'::jsonb;
  v_quote jsonb;
  v_auto jsonb;
  v_code text;
  v_code_list text[] := ARRAY[]::text[];
  v_ids uuid[] := ARRAY[]::uuid[];
  v_names text[] := ARRAY[]::text[];
  v_stack_allowed boolean := false;
  v_prev_stackable boolean := true;
  v_stackable boolean;
  v_amount numeric := 0;
  v_gift_total numeric := 0;
  v_discount numeric := 0;
  v_item_discount numeric := 0;
  v_cap numeric := 0;
  v_qty integer := 0;
  v_gift jsonb;
BEGIN
  SELECT coalesce(promotion_stacking_enabled,false) INTO v_stack_allowed
  FROM public.shop_settings WHERE id=1;
  IF nullif(btrim(coalesce(p_code,'')),'') IS NOT NULL THEN
    SELECT array_agg(code ORDER BY code) INTO v_codes
    FROM (SELECT DISTINCT upper(btrim(code)) code
          FROM unnest(string_to_array(p_code,',')) AS codes(code) WHERE btrim(code)<>'') c;
    IF coalesce(cardinality(v_codes),0)=0 OR cardinality(v_codes)>5 THEN
      RETURN jsonb_build_object('valid',false,'message','ระบุคูปองได้ไม่เกิน 5 รหัส');
    END IF;
    IF cardinality(v_codes)>1 AND NOT v_stack_allowed THEN
      RETURN jsonb_build_object('valid',false,'message','ร้านปิดการใช้โปรโมชั่นซ้อนกัน');
    END IF;
  END IF;

  -- Automatic promotion is applied with a coupon only when the owner enables stacking
  -- and both promotions explicitly allow it. A non-stackable automatic rule never blocks a code.
  IF v_stack_allowed AND coalesce(cardinality(v_codes),0)>0
     AND NOT EXISTS(SELECT 1 FROM public.promotions p
       WHERE upper(p.code)=ANY(v_codes) AND p.stackable IS NOT TRUE) THEN
    v_auto:=public.quote_promotion_single_329(NULL,p_channel,p_subtotal,p_weight_grams,
      p_delivery_fee,p_customer_phone,p_products);
    IF coalesce((v_auto->>'valid')::boolean,false) AND v_auto->>'promotion_id' IS NOT NULL
       AND coalesce((v_auto->>'stackable')::boolean,false) THEN
      v_quote:=v_auto;
      v_prev_stackable:=true;
      v_stackable:=true;
      v_amount:=coalesce((v_quote->>'discount_amount')::numeric,0);
      v_cap:=greatest(0,p_subtotal+p_delivery_fee+coalesce((v_quote->>'gift_retail_amount')::numeric,0));
      v_item_discount:=least(v_amount,v_cap);
      v_discount:=v_item_discount;
      v_gift_total:=coalesce((v_quote->>'gift_retail_amount')::numeric,0);
      v_ids:=array_append(v_ids,(v_quote->>'promotion_id')::uuid);
      v_names:=array_append(v_names,v_quote->>'code');
      v_applied:=v_applied||jsonb_build_array(jsonb_build_object(
        'promotion_id',v_quote->>'promotion_id','code',v_quote->>'code','name',v_quote->>'name',
        'promotion_type',v_quote->>'promotion_type','discount_amount',v_item_discount,
        'gift_retail_amount',coalesce((v_quote->>'gift_retail_amount')::numeric,0)));
      FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_quote->'gifts','[]'::jsonb)) LOOP
        v_gifts:=v_gifts||jsonb_build_array(v_gift||jsonb_build_object('promotion_name',v_quote->>'name'));
      END LOOP;
    END IF;
  END IF;

  IF coalesce(cardinality(v_codes),0)=0 THEN
    v_quote:=public.quote_promotion_single_329(NULL,p_channel,p_subtotal,p_weight_grams,
      p_delivery_fee,p_customer_phone,p_products);
    IF NOT coalesce((v_quote->>'valid')::boolean,false) THEN RETURN v_quote; END IF;
    IF v_quote->>'promotion_id' IS NULL THEN RETURN v_quote; END IF;
    v_amount:=coalesce((v_quote->>'discount_amount')::numeric,0);
    v_gift_total:=coalesce((v_quote->>'gift_retail_amount')::numeric,0);
    v_cap:=greatest(0,p_subtotal+p_delivery_fee+v_gift_total);
    v_discount:=least(v_amount,v_cap);
    v_ids:=array_append(v_ids,(v_quote->>'promotion_id')::uuid);
    v_names:=array_append(v_names,v_quote->>'code');
    v_applied:=jsonb_build_array(jsonb_build_object('promotion_id',v_quote->>'promotion_id',
      'code',v_quote->>'code','name',v_quote->>'name','promotion_type',v_quote->>'promotion_type',
      'discount_amount',v_discount,'gift_retail_amount',v_gift_total));
    FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_quote->'gifts','[]'::jsonb)) LOOP
      v_gifts:=v_gifts||jsonb_build_array(v_gift||jsonb_build_object('promotion_name',v_quote->>'name'));
    END LOOP;
  ELSE
    FOREACH v_code IN ARRAY v_codes LOOP
      v_quote:=public.quote_promotion_single_329(v_code,p_channel,p_subtotal,p_weight_grams,
        p_delivery_fee,p_customer_phone,p_products);
      IF NOT coalesce((v_quote->>'valid')::boolean,false) THEN RETURN v_quote; END IF;
      v_stackable:=coalesce((v_quote->>'stackable')::boolean,false);
      IF cardinality(v_ids)>0 AND (NOT v_stack_allowed OR NOT v_prev_stackable OR NOT v_stackable) THEN
        RETURN jsonb_build_object('valid',false,'message','โปรโมชั่นที่เลือกไม่อนุญาตให้ใช้ร่วมกัน');
      END IF;
      v_amount:=coalesce((v_quote->>'discount_amount')::numeric,0);
      v_gift_total:=v_gift_total+coalesce((v_quote->>'gift_retail_amount')::numeric,0);
      v_cap:=greatest(0,p_subtotal+p_delivery_fee+v_gift_total-v_discount);
      v_item_discount:=least(v_amount,v_cap);
      v_discount:=v_discount+v_item_discount;
      v_ids:=array_append(v_ids,(v_quote->>'promotion_id')::uuid);
      v_names:=array_append(v_names,v_quote->>'code');
      v_applied:=v_applied||jsonb_build_array(jsonb_build_object(
        'promotion_id',v_quote->>'promotion_id','code',v_quote->>'code','name',v_quote->>'name',
        'promotion_type',v_quote->>'promotion_type','discount_amount',v_item_discount,
        'gift_retail_amount',coalesce((v_quote->>'gift_retail_amount')::numeric,0)));
      FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_quote->'gifts','[]'::jsonb)) LOOP
        v_gifts:=v_gifts||jsonb_build_array(v_gift||jsonb_build_object('promotion_name',v_quote->>'name'));
      END LOOP;
      v_prev_stackable:=v_stackable;
    END LOOP;
  END IF;

  SELECT coalesce(sum((value->>'quantity')::integer),0)::integer INTO v_qty
  FROM jsonb_array_elements(v_gifts);
  RETURN jsonb_build_object('valid',true,'promotion_id',v_ids[1],
    'promotion_ids',to_jsonb(v_ids),'code',array_to_string(v_names,', '),
    'name',(SELECT string_agg(value->>'name',' + ' ORDER BY ord)
            FROM jsonb_array_elements(v_applied) WITH ORDINALITY x(value,ord)),
    'promotion_type','stacked','discount_amount',round(v_discount,2),
    'gift_retail_amount',round(v_gift_total,2),'gifts',v_gifts,
    'stackable',v_stack_allowed,'subtotal_amount',round(p_subtotal+v_gift_total,2),
    'net_amount',round(greatest(0,p_subtotal+p_delivery_fee+v_gift_total-v_discount),2),
    'applied_promotions',v_applied,'promotion_codes',to_jsonb(v_names));
END;
$function$;
REVOKE ALL ON FUNCTION public.quote_promotion_cart_329(text,text,numeric,integer,numeric,text,jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.quote_promotion_cart_329(text,text,numeric,integer,numeric,text,jsonb)
  TO anon,authenticated;

-- Store the application IDs and per-promotion discount in the order itself for receipt/report history.
DO $migration$
DECLARE def text; old text; replacement text;
BEGIN
  def:=replace(pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure),chr(13)||chr(10),chr(10));
  def:=replace(def,'  v_promotion_id uuid;','  v_promotion_id uuid;'||chr(10)||'  v_promotion_ids uuid[];');
  def:=replace(def,'      v_promotion_id := nullif(v_promotion->>''promotion_id'','''')::uuid;',
    '      v_promotion_id := nullif(v_promotion->>''promotion_id'','''')::uuid;'||chr(10)||
    '      SELECT coalesce(array_agg(value::uuid),''{}''::uuid[]) INTO v_promotion_ids FROM jsonb_array_elements_text(coalesce(v_promotion->''promotion_ids'',''[]''::jsonb));');
  old:='          promotion_id = v_promotion_id,'||chr(10)||'          promotion_code = v_promotion->>''code'',';
  replacement:='          promotion_id = v_promotion_id,'||chr(10)||
    '          promotion_ids_329 = coalesce(v_promotion_ids,''{}''::uuid[]),'||chr(10)||
    '          promotion_applications_329 = coalesce(v_promotion->''applied_promotions'',''[]''::jsonb),'||chr(10)||
    '          promotion_code = v_promotion->>''code'',';
  IF position(old IN def)=0 OR position('v_promotion_id := nullif' IN def)=0 THEN
    RAISE EXCEPTION 'Could not safely extend online promotion order fields';
  END IF;
  def:=replace(def,old,replacement);
  EXECUTE def;
END
$migration$;

CREATE OR REPLACE FUNCTION public.apply_pos_promotion_before_stock_329()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_order public.orders%ROWTYPE; v_code text; v_quote jsonb; v_products jsonb; v_gift jsonb;
BEGIN
  IF current_setting('mala.promotion_mode',true) IS DISTINCT FROM 'true' THEN RETURN NEW; END IF;
  SELECT * INTO v_order FROM public.orders WHERE id=NEW.order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'POS order not found'; END IF;
  v_code:=nullif(btrim(current_setting('mala.promotion_code',true)),'');
  IF v_code IS NULL AND NOT EXISTS(SELECT 1 FROM public.shop_settings WHERE id=1 AND promotions_enabled) THEN
    UPDATE public.orders SET subtotal_amount=total_amount,discount_amount=0,delivery_fee_amount=0,
      promotion_id=NULL,promotion_code=NULL,promotion_ids_329='{}'::uuid[],promotion_applications_329='[]'::jsonb
      WHERE id=v_order.id;
    RETURN NEW;
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',p.product_id,'quantity',p.qty)),'[]'::jsonb)
    INTO v_products FROM (SELECT product_id,sum(quantity)::integer qty FROM public.order_product_items
      WHERE order_id=v_order.id AND product_id IS NOT NULL GROUP BY product_id) p;
  v_quote:=public.quote_promotion_cart_329(v_code,'pos',v_order.total_amount,v_order.total_weight,0,v_order.customer_phone,v_products);
  IF coalesce((v_quote->>'valid')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION '%',coalesce(v_quote->>'message','โปรโมชั่น POS ใช้ไม่ได้'); END IF;
  FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_quote->'gifts','[]'::jsonb)) LOOP
    INSERT INTO public.order_product_items(order_id,product_id,product_name,quantity,unit_price,note)
    SELECT v_order.id,p.id,p.name,(v_gift->>'quantity')::integer,0,'ของแถม: '||coalesce(v_gift->>'promotion_name','โปรโมชั่น')
      FROM public.products p WHERE p.id=(v_gift->>'product_id')::uuid AND p.is_available FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'สินค้าแถมปิดขายแล้ว'; END IF;
  END LOOP;
  UPDATE public.orders SET total_amount=(v_quote->>'net_amount')::numeric,
    subtotal_amount=(v_quote->>'subtotal_amount')::numeric,
    discount_amount=(v_quote->>'discount_amount')::numeric,delivery_fee_amount=0,
    promotion_id=nullif(v_quote->>'promotion_id','')::uuid,
    promotion_ids_329=ARRAY(SELECT value::uuid FROM jsonb_array_elements_text(coalesce(v_quote->'promotion_ids','[]'::jsonb))),
    promotion_applications_329=coalesce(v_quote->'applied_promotions','[]'::jsonb),
    promotion_code=v_quote->>'code' WHERE id=v_order.id;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_order_promotion_redemption_329()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE app jsonb; app_ids uuid[];
BEGIN
  IF NEW.order_status='cancelled' AND OLD.order_status IS DISTINCT FROM 'cancelled' THEN
    DELETE FROM public.promotion_redemptions WHERE order_id=NEW.id;
    RETURN NEW;
  END IF;
  IF NEW.order_status IS DISTINCT FROM 'cancelled'
     AND (NEW.promotion_ids_329 IS DISTINCT FROM OLD.promotion_ids_329
          OR NEW.promotion_applications_329 IS DISTINCT FROM OLD.promotion_applications_329
          OR OLD.promotion_id IS DISTINCT FROM NEW.promotion_id) THEN
    IF jsonb_typeof(coalesce(NEW.promotion_applications_329,'[]'::jsonb))='array'
       AND jsonb_array_length(coalesce(NEW.promotion_applications_329,'[]'::jsonb))>0 THEN
      FOR app IN SELECT value FROM jsonb_array_elements(NEW.promotion_applications_329) LOOP
        INSERT INTO public.promotion_redemptions(promotion_id,order_id,customer_key_hash,channel,discount_amount)
        VALUES((app->>'promotion_id')::uuid,NEW.id,
          CASE WHEN nullif(regexp_replace(coalesce(NEW.customer_phone,''),'[^0-9]','','g'),'') IS NULL THEN NULL
            ELSE encode(extensions.digest(regexp_replace(NEW.customer_phone,'[^0-9]','','g'),'sha256'),'hex') END,
          coalesce(nullif(current_setting('mala.promotion_channel',true),''),'online'),
          coalesce((app->>'discount_amount')::numeric,0)) ON CONFLICT(promotion_id,order_id) DO NOTHING;
      END LOOP;
    ELSIF NEW.promotion_id IS NOT NULL THEN
      INSERT INTO public.promotion_redemptions(promotion_id,order_id,customer_key_hash,channel,discount_amount)
      VALUES(NEW.promotion_id,NEW.id,NULL,coalesce(nullif(current_setting('mala.promotion_channel',true),''),'online'),NEW.discount_amount)
      ON CONFLICT(promotion_id,order_id) DO NOTHING;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.record_order_promotion_redemption_329() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS release_cancelled_promotion_redemption_329 ON public.orders;
CREATE TRIGGER release_cancelled_promotion_redemption_329
AFTER UPDATE OF order_status,promotion_id,promotion_ids_329,promotion_applications_329 ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.record_order_promotion_redemption_329();

DO $migration$
DECLARE def text; old text; replacement text;
BEGIN
  def:=pg_get_functiondef('public.pos_create_sale_329(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text)'::regprocedure);
  old:=E'  IF coalesce((v_result->>''duplicate'')::boolean,false) THEN\n    IF nullif(btrim(coalesce(p_promotion_code,'''')),'''') IS NOT NULL\n       AND upper(coalesce(v_order.promotion_code,''''))<>upper(btrim(p_promotion_code)) THEN\n      RAISE EXCEPTION ''Request key already belongs to a different promotion'';\n    END IF;';
  replacement:=E'  IF coalesce((v_result->>''duplicate'')::boolean,false) THEN\n    IF nullif(btrim(coalesce(p_promotion_code,'''')),'''') IS NOT NULL AND EXISTS (\n      SELECT 1 FROM unnest(string_to_array(upper(btrim(p_promotion_code)), '','')) requested(code)\n      WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(v_order.promotion_applications_329,''[]''::jsonb)) a(value)\n        WHERE upper(btrim(a.value->>''code''))=upper(btrim(requested.code)))\n    ) THEN RAISE EXCEPTION ''Request key already belongs to a different promotion''; END IF;';
  IF position(old IN def)=0 THEN RAISE EXCEPTION 'Could not safely extend POS promotion idempotency check'; END IF;
  def:=replace(def,old,replacement);
  EXECUTE def;
END
$migration$;
