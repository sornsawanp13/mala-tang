-- Customer chat and verified order reviews. No customer data is seeded.
ALTER TABLE public.order_reviews
  ADD COLUMN IF NOT EXISTS owner_reply text,
  ADD COLUMN IF NOT EXISTS replied_at timestamptz,
  ADD COLUMN IF NOT EXISTS hidden_at timestamptz;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS completed_at timestamptz;

CREATE OR REPLACE FUNCTION public.set_order_completed_at_331()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.order_status = 'completed' AND OLD.order_status IS DISTINCT FROM NEW.order_status THEN
    NEW.completed_at := coalesce(NEW.completed_at, now());
  END IF;
  RETURN NEW;
END;
$$;
CREATE OR REPLACE TRIGGER set_order_completed_at_331 BEFORE UPDATE OF order_status ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.set_order_completed_at_331();

CREATE OR REPLACE FUNCTION public.list_customer_chat_messages(p_order_id uuid, p_tracking_token text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_order jsonb;
BEGIN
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
$$;
REVOKE ALL ON FUNCTION public.list_customer_chat_messages(uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_customer_chat_messages(uuid,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.send_customer_chat_message(p_order_id uuid, p_tracking_token text, p_message text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_order jsonb;
  v_hours integer;
BEGIN
  IF nullif(btrim(p_message), '') IS NULL OR char_length(p_message) > 1000 THEN
    RAISE EXCEPTION 'ข้อความต้องมีความยาว 1 ถึง 1000 ตัวอักษร';
  END IF;
  v_order := public.track_order(p_order_id, p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN
    RAISE EXCEPTION 'ไม่พบออเดอร์หรือรหัสติดตามไม่ถูกต้อง';
  END IF;
  SELECT chat_after_close_hours INTO v_hours FROM public.shop_settings WHERE id = 1 AND chat_enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'ร้านปิดแชท'; END IF;
  IF v_order->>'order_status' IN ('completed','cancelled') AND EXISTS (
    SELECT 1 FROM public.orders o WHERE o.id=p_order_id
      AND now() - coalesce(o.delivery_completed_at,o.completed_at,o.cancelled_at,o.created_at) > make_interval(hours => v_hours)
  ) THEN
    RAISE EXCEPTION 'หมดเวลาแชทของออเดอร์นี้แล้ว';
  END IF;
  INSERT INTO public.order_chat_messages(order_id,sender_type,message)
  VALUES (p_order_id,'customer',btrim(p_message));
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.send_customer_chat_message(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.send_customer_chat_message(uuid,text,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.send_staff_chat_message(p_order_id uuid, p_message text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_permission('manage_orders') THEN
    RAISE EXCEPTION 'ไม่มีสิทธิ์ส่งข้อความ';
  END IF;
  IF nullif(btrim(p_message), '') IS NULL OR char_length(p_message) > 1000 THEN
    RAISE EXCEPTION 'ข้อความต้องมีความยาว 1 ถึง 1000 ตัวอักษร';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.orders o JOIN public.shop_settings s ON s.id=1
    WHERE o.id=p_order_id AND s.chat_enabled AND (
      o.order_status NOT IN ('completed','cancelled') OR
      now()-coalesce(o.delivery_completed_at,o.completed_at,o.cancelled_at,o.created_at)<=make_interval(hours=>s.chat_after_close_hours)
    )
  ) THEN RAISE EXCEPTION 'ไม่พบออเดอร์หรือหมดเวลาแชท'; END IF;
  INSERT INTO public.order_chat_messages(order_id,sender_type,staff_user_id,message)
  VALUES (p_order_id,'staff',auth.uid(),btrim(p_message));
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.send_staff_chat_message(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_staff_chat_message(uuid,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.submit_order_review(p_order_id uuid,p_tracking_token text,p_rating integer,p_comment text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_order jsonb; v_staff uuid;
BEGIN
  v_order := public.track_order(p_order_id,p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN RAISE EXCEPTION 'รหัสติดตามไม่ถูกต้อง'; END IF;
  IF v_order->>'order_status' <> 'completed' THEN RAISE EXCEPTION 'รีวิวได้หลังออเดอร์เสร็จสิ้น'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.shop_settings WHERE id=1 AND reviews_enabled) THEN RAISE EXCEPTION 'ร้านปิดรับรีวิว'; END IF;
  IF p_rating NOT BETWEEN 1 AND 5 OR char_length(coalesce(p_comment,'')) > 1000 THEN RAISE EXCEPTION 'คะแนนหรือข้อความรีวิวไม่ถูกต้อง'; END IF;
  INSERT INTO public.order_reviews(order_id,rating,comment) VALUES (p_order_id,p_rating,nullif(btrim(p_comment),'')) ON CONFLICT(order_id) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'ออเดอร์นี้มีรีวิวแล้ว'; END IF;
  IF v_order->>'fulfillment_type'='delivery' THEN
    SELECT delivery_staff_id INTO v_staff FROM public.orders WHERE id=p_order_id;
    IF v_staff IS NOT NULL THEN
      INSERT INTO public.staff_service_reviews(order_id,staff_user_id,rating,comment)
      VALUES (p_order_id,v_staff,p_rating,nullif(btrim(p_comment),'')) ON CONFLICT(order_id,staff_user_id) DO NOTHING;
      IF NOT FOUND THEN RAISE EXCEPTION 'ออเดอร์นี้มีรีวิวผู้จัดส่งแล้ว'; END IF;
    END IF;
  END IF;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_order_review(uuid,text,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_order_review(uuid,text,integer,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.submit_delivery_review(p_order_id uuid,p_tracking_token text,p_rating integer,p_comment text DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_order jsonb; v_staff uuid;
BEGIN
  v_order := public.track_order(p_order_id,p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN RAISE EXCEPTION 'รหัสติดตามไม่ถูกต้อง'; END IF;
  IF v_order->>'order_status' <> 'completed' OR v_order->>'fulfillment_type' <> 'delivery' THEN RAISE EXCEPTION 'ยังรีวิวผู้จัดส่งไม่ได้'; END IF;
  SELECT delivery_staff_id INTO v_staff FROM public.orders WHERE id=p_order_id;
  IF v_staff IS NULL THEN RAISE EXCEPTION 'ออเดอร์นี้ไม่มีพนักงานจัดส่งที่ได้รับมอบหมาย'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.shop_settings WHERE id=1 AND reviews_enabled) THEN RAISE EXCEPTION 'ร้านปิดรับรีวิว'; END IF;
  IF p_rating NOT BETWEEN 1 AND 5 OR char_length(coalesce(p_comment,'')) > 1000 THEN RAISE EXCEPTION 'คะแนนหรือข้อความรีวิวไม่ถูกต้อง'; END IF;
  INSERT INTO public.staff_service_reviews(order_id,staff_user_id,rating,comment) VALUES (p_order_id,v_staff,p_rating,nullif(btrim(p_comment),'')) ON CONFLICT(order_id,staff_user_id) DO NOTHING;
  IF NOT FOUND THEN RAISE EXCEPTION 'ออเดอร์นี้มีรีวิวผู้จัดส่งแล้ว'; END IF;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.submit_delivery_review(uuid,text,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_delivery_review(uuid,text,integer,text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.manage_order_review(p_review_id uuid,p_reply text,p_hidden boolean)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_admin() THEN RAISE EXCEPTION 'ไม่มีสิทธิ์จัดการรีวิว'; END IF;
  IF p_reply IS NOT NULL AND char_length(p_reply)>1000 THEN RAISE EXCEPTION 'คำตอบยาวเกินไป'; END IF;
  UPDATE public.order_reviews SET owner_reply=nullif(btrim(p_reply),''),replied_at=CASE WHEN nullif(btrim(p_reply),'') IS NULL THEN NULL ELSE now() END,hidden_at=CASE WHEN p_hidden THEN now() ELSE NULL END WHERE id=p_review_id;
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.manage_order_review(uuid,text,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manage_order_review(uuid,text,boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.list_public_order_reviews()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM public.shop_settings WHERE id=1 AND reviews_enabled) THEN
    coalesce((SELECT jsonb_agg(jsonb_build_object('rating',rating,'comment',comment,'owner_reply',owner_reply,'created_at',created_at) ORDER BY created_at DESC)
      FROM (SELECT rating,comment,owner_reply,created_at FROM public.order_reviews WHERE hidden_at IS NULL ORDER BY created_at DESC LIMIT 100) r),'[]'::jsonb)
    ELSE '[]'::jsonb END
$$;
REVOKE ALL ON FUNCTION public.list_public_order_reviews() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.list_public_order_reviews() TO anon, authenticated;
