CREATE OR REPLACE FUNCTION public.list_customer_chat_messages(p_order_id uuid, p_tracking_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_order jsonb;
BEGIN
  IF NOT EXISTS (SELECT FROM public.shop_settings WHERE id=1 AND chat_enabled) THEN
    RETURN '[]'::jsonb;
  END IF;
  v_order := public.track_order(p_order_id, p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN
    RETURN '[]'::jsonb;
  END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id', m.id, 'sender_type', m.sender_type, 'message', m.message,
      'image_path', m.image_path, 'created_at', m.created_at
    ) ORDER BY m.created_at, m.id)
    FROM public.order_chat_messages m WHERE m.order_id = p_order_id
  ), '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_feature_entry()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare flags jsonb:=public.read_shop_features();
begin
 if tg_table_name='order_chat_messages' then
  if new.image_path is not null and not (flags->>'chat_images')::boolean then raise exception 'ร้านปิดการส่งภาพ';end if;
 elsif tg_table_name='order_reviews' then
  if tg_op='UPDATE' and new.owner_reply is distinct from old.owner_reply and not ((flags->>'reviews_enabled')::boolean and (flags->>'review_reply')::boolean) then raise exception 'ร้านปิดการตอบรีวิว';end if;
  if tg_op='INSERT' and new.delivery_rating is not null and not (flags->>'driver_reviews')::boolean then raise exception 'ร้านปิดรีวิวการจัดส่ง';end if;
 elsif tg_table_name='staff_service_reviews' then
  if not (flags->>'driver_reviews')::boolean then raise exception 'ร้านปิดรีวิวพนักงาน';end if;
 elsif tg_table_name='shop_expenses' then
  if not (flags->>'expenses_enabled')::boolean then raise exception 'ร้านปิดการบันทึกรายจ่าย';end if;
 elsif tg_table_name='order_bowls' then
  if new.bowl_number>1 and not (flags->>'multiple_bowls')::boolean then raise exception 'ร้านปิดการสั่งหลายถ้วย';end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION public.submit_order_review(p_order_id uuid, p_tracking_token text, p_rating integer, p_comment text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_order jsonb; v_staff uuid;
BEGIN
  v_order := public.track_order(p_order_id,p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN RAISE EXCEPTION 'รหัสติดตามไม่ถูกต้อง'; END IF;
  IF v_order->>'order_status' <> 'completed' THEN RAISE EXCEPTION 'รีวิวได้หลังออเดอร์เสร็จสิ้น'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.shop_settings WHERE id=1 AND reviews_enabled) THEN RAISE EXCEPTION 'ร้านปิดรับรีวิว'; END IF;
  IF p_rating NOT BETWEEN 1 AND 5 OR char_length(coalesce(p_comment,'')) > 1000 THEN RAISE EXCEPTION 'คะแนนหรือข้อความรีวิวไม่ถูกต้อง'; END IF;
  INSERT INTO public.order_reviews(order_id,rating,comment) VALUES (p_order_id,p_rating,nullif(btrim(p_comment),'')) ON CONFLICT(order_id) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'ออเดอร์นี้มีรีวิวแล้ว'; END IF;
  IF v_order->>'fulfillment_type'='delivery' AND (public.read_shop_features()->>'driver_reviews')::boolean THEN
    SELECT delivery_staff_id INTO v_staff FROM public.orders WHERE id=p_order_id;
    IF v_staff IS NOT NULL THEN
      INSERT INTO public.staff_service_reviews(order_id,staff_user_id,rating,comment)
      VALUES (p_order_id,v_staff,p_rating,nullif(btrim(p_comment),'')) ON CONFLICT(order_id,staff_user_id) DO NOTHING;
      IF NOT FOUND THEN RAISE EXCEPTION 'ออเดอร์นี้มีรีวิวผู้จัดส่งแล้ว'; END IF;
    END IF;
  END IF;
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.submit_verified_order_review(p_order_id uuid, p_tracking_token text, p_rating integer, p_delivery_rating integer DEFAULT NULL::integer, p_comment text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_order jsonb;
  v_staff_id uuid;
BEGIN
  IF p_rating NOT BETWEEN 1 AND 5 OR p_delivery_rating NOT BETWEEN 1 AND 5
     OR char_length(coalesce(p_comment,''))>1000 THEN
    RAISE EXCEPTION 'คะแนนหรือข้อความรีวิวไม่ถูกต้อง';
  END IF;
  v_order:=public.track_order(p_order_id,p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN
    RAISE EXCEPTION 'รหัสติดตามไม่ถูกต้อง';
  END IF;
  IF v_order->>'order_status'<>'completed' THEN
    RAISE EXCEPTION 'รีวิวได้หลังออเดอร์เสร็จสิ้น';
  END IF;
  IF NOT EXISTS(SELECT FROM public.shop_settings WHERE id=1 AND reviews_enabled) THEN
    RAISE EXCEPTION 'ร้านปิดรับรีวิว';
  END IF;
  IF v_order->>'fulfillment_type'='delivery' THEN
    IF (public.read_shop_features()->>'driver_reviews')::boolean THEN
      IF p_delivery_rating IS NULL THEN RAISE EXCEPTION 'กรุณาให้คะแนนการจัดส่ง'; END IF;
    ELSIF p_delivery_rating IS NOT NULL THEN
      RAISE EXCEPTION 'ร้านปิดรีวิวการจัดส่ง';
    END IF;
  ELSIF p_delivery_rating IS NOT NULL THEN
    RAISE EXCEPTION 'ออเดอร์รับที่ร้านไม่มีคะแนนจัดส่ง';
  END IF;
  INSERT INTO public.order_reviews(order_id,rating,delivery_rating,comment)
    VALUES(p_order_id,p_rating,p_delivery_rating,nullif(btrim(p_comment),''));
  IF p_delivery_rating IS NOT NULL THEN
    SELECT delivery_staff_id INTO v_staff_id FROM public.orders WHERE id=p_order_id;
    IF v_staff_id IS NOT NULL THEN
      INSERT INTO public.staff_service_reviews(order_id,staff_user_id,rating,comment)
        VALUES(p_order_id,v_staff_id,p_delivery_rating,nullif(btrim(p_comment),''))
        ON CONFLICT(order_id,staff_user_id) DO NOTHING;
    END IF;
  END IF;
  RETURN true;
END;
$function$;
