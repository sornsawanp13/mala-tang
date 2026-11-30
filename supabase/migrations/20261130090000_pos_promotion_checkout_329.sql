-- POS promotion application runs before the existing stock/cost reservation triggers.
-- No catalog, stock, or cost values are changed by this migration.
CREATE OR REPLACE FUNCTION public.apply_pos_promotion_before_stock_329()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_order public.orders%ROWTYPE;
  v_code text;
  v_quote jsonb;
  v_products jsonb;
  v_gift record;
BEGIN
  IF current_setting('mala.promotion_mode',true) IS DISTINCT FROM 'true' THEN
    RETURN NEW;
  END IF;
  SELECT * INTO v_order FROM public.orders WHERE id=NEW.order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'POS order not found'; END IF;
  v_code:=nullif(btrim(current_setting('mala.promotion_code',true)),'');
  IF v_code IS NULL AND NOT EXISTS(SELECT 1 FROM public.shop_settings WHERE id=1 AND promotions_enabled) THEN
    UPDATE public.orders SET subtotal_amount=total_amount,discount_amount=0,delivery_fee_amount=0,
      promotion_id=NULL,promotion_code=NULL WHERE id=v_order.id;
    RETURN NEW;
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',p.product_id,'quantity',p.qty)),'[]'::jsonb)
    INTO v_products
  FROM (SELECT product_id,sum(quantity)::integer AS qty FROM public.order_product_items
        WHERE order_id=v_order.id AND product_id IS NOT NULL GROUP BY product_id) p;
  v_quote:=public.quote_promotion_cart_329(v_code,'pos',v_order.total_amount,v_order.total_weight,
    0,v_order.customer_phone,v_products);
  IF coalesce((v_quote->>'valid')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION '%',coalesce(v_quote->>'message','โปรโมชั่น POS ใช้ไม่ได้');
  END IF;
  FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_quote->'gifts','[]'::jsonb)) LOOP
    INSERT INTO public.order_product_items(order_id,product_id,product_name,quantity,unit_price,note)
    SELECT v_order.id,p.id,p.name,(v_gift.value->>'quantity')::integer,0,
      'ของแถม: '||coalesce(v_quote->>'name','โปรโมชั่น')
    FROM public.products p
    WHERE p.id=(v_gift.value->>'product_id')::uuid AND p.is_available
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'สินค้าแถมปิดขายแล้ว'; END IF;
  END LOOP;
  UPDATE public.orders SET
    total_amount=(v_quote->>'net_amount')::numeric,
    subtotal_amount=(v_quote->>'subtotal_amount')::numeric,
    discount_amount=(v_quote->>'discount_amount')::numeric,
    delivery_fee_amount=0,
    promotion_id=nullif(v_quote->>'promotion_id','')::uuid,
    promotion_code=v_quote->>'code'
  WHERE id=v_order.id;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.apply_pos_promotion_before_stock_329() FROM PUBLIC,anon,authenticated;

DROP TRIGGER IF EXISTS apply_pos_promotion_before_stock_329 ON public.order_v5_requests;
CREATE TRIGGER apply_pos_promotion_before_stock_329
BEFORE INSERT ON public.order_v5_requests
FOR EACH ROW EXECUTE FUNCTION public.apply_pos_promotion_before_stock_329();

CREATE OR REPLACE FUNCTION public.pos_create_sale_329(
  p_shift uuid,p_key uuid,p_bowls jsonb,p_products jsonb,p_received numeric,
  p_expected_total numeric,p_payment_method text,p_promotion_code text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_result jsonb;
  v_order public.orders%ROWTYPE;
  v_receipt public.pos_receipts%ROWTYPE;
  v_safe_received numeric;
BEGIN
  IF auth.uid() IS NULL OR public.has_permission('collect_pos_payments') IS NOT TRUE THEN
    RAISE EXCEPTION 'Permission denied';
  END IF;
  IF p_payment_method NOT IN ('cash','promptpay') OR p_expected_total IS NULL
     OR p_expected_total<=0 OR p_expected_total>100000 OR p_expected_total<>round(p_expected_total,2)
     OR (p_payment_method='cash' AND (p_received IS NULL OR p_received<0 OR p_received>10000000 OR p_received<>round(p_received,2)))
     OR (p_payment_method='promptpay' AND p_received IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid amount';
  END IF;
  IF nullif(btrim(coalesce(p_promotion_code,'')),'') IS NOT NULL THEN
    PERFORM 1 FROM public.promotions WHERE upper(code)=upper(btrim(p_promotion_code)) FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบรหัสโปรโมชั่น'; END IF;
  END IF;
  PERFORM set_config('mala.promotion_mode','true',true);
  PERFORM set_config('mala.promotion_channel','pos',true);
  PERFORM set_config('mala.promotion_code',coalesce(btrim(p_promotion_code),''),true);
  IF p_payment_method='cash' THEN
    v_safe_received:=greatest(p_received,p_expected_total);
    v_result:=public.pos_create_sale(p_shift,p_key,p_bowls,p_products,v_safe_received,p_expected_total);
  ELSE
    v_result:=public.pos_create_sale(p_shift,p_key,p_bowls,p_products,NULL,p_expected_total,'promptpay');
  END IF;
  SELECT * INTO STRICT v_order FROM public.orders WHERE id=(v_result->>'order_id')::uuid;
  IF coalesce((v_result->>'duplicate')::boolean,false) THEN
    IF nullif(btrim(coalesce(p_promotion_code,'')),'') IS NOT NULL
       AND upper(coalesce(v_order.promotion_code,''))<>upper(btrim(p_promotion_code)) THEN
      RAISE EXCEPTION 'Request key already belongs to a different promotion';
    END IF;
    IF p_payment_method='cash' THEN
      SELECT * INTO STRICT v_receipt FROM public.pos_receipts
      WHERE order_id=v_order.id AND shift_id=p_shift AND cashier_id=auth.uid();
      IF v_receipt.received IS DISTINCT FROM p_received THEN
        RAISE EXCEPTION 'Request key already belongs to a different cash amount';
      END IF;
    END IF;
  ELSE
    IF p_payment_method='cash' THEN
      IF p_received<v_order.total_amount THEN RAISE EXCEPTION 'เงินสดรับไม่พอยอดสุทธิ'; END IF;
      UPDATE public.pos_receipts SET amount=v_order.total_amount,received=p_received,
        change_amount=p_received-v_order.total_amount
      WHERE order_id=v_order.id AND shift_id=p_shift AND cashier_id=auth.uid();
      IF NOT FOUND THEN RAISE EXCEPTION 'POS receipt missing'; END IF;
    END IF;
  END IF;
  RETURN v_result||jsonb_build_object('total_amount',v_order.total_amount,
    'subtotal_amount',v_order.subtotal_amount,'discount_amount',v_order.discount_amount,
    'promotion_code',v_order.promotion_code,'delivery_fee_amount',v_order.delivery_fee_amount,
    'received',CASE WHEN p_payment_method='cash' THEN p_received ELSE NULL END,
    'change_amount',CASE WHEN p_payment_method='cash' THEN p_received-v_order.total_amount ELSE NULL END);
END;
$function$;
REVOKE ALL ON FUNCTION public.pos_create_sale_329(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.pos_create_sale_329(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text) TO authenticated;

-- Promotion redemption records use the transaction's explicit sale channel.
CREATE OR REPLACE FUNCTION public.record_order_promotion_redemption_329()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE v_channel text:=coalesce(nullif(current_setting('mala.promotion_channel',true),''),'online');
BEGIN
  IF NEW.promotion_id IS NOT NULL AND NEW.order_status IS DISTINCT FROM 'cancelled'
     AND OLD.promotion_id IS DISTINCT FROM NEW.promotion_id THEN
    INSERT INTO public.promotion_redemptions
      (promotion_id,order_id,customer_key_hash,channel,discount_amount)
    VALUES (
      NEW.promotion_id,NEW.id,
      CASE WHEN nullif(regexp_replace(coalesce(NEW.customer_phone,''),'[^0-9]','','g'),'') IS NULL THEN NULL
        ELSE encode(extensions.digest(regexp_replace(NEW.customer_phone,'[^0-9]','','g'),'sha256'),'hex') END,
      v_channel,NEW.discount_amount
    )
    ON CONFLICT (promotion_id,order_id) DO NOTHING;
  END IF;
  IF NEW.promotion_id IS NOT NULL AND NEW.order_status='cancelled' AND OLD.order_status IS DISTINCT FROM 'cancelled' THEN
    DELETE FROM public.promotion_redemptions WHERE order_id=NEW.id AND promotion_id=NEW.promotion_id;
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.record_order_promotion_redemption_329() FROM PUBLIC,anon,authenticated;
