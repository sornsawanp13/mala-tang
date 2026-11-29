-- Add private customer and staff image messages to existing order chat.
-- Existing text messages, orders, and storage objects are preserved.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('chat-images','chat-images',false,5242880,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT(id) DO NOTHING;

CREATE POLICY mala_chat_images_staff_read ON storage.objects
FOR SELECT TO authenticated USING (
  bucket_id='chat-images'
  AND public.has_permission('manage_orders')
  AND EXISTS (
    SELECT 1 FROM public.order_chat_messages m
    JOIN public.shop_settings s ON s.id=1 AND s.chat_enabled
    WHERE m.image_path=storage.objects.name
  )
);

CREATE POLICY mala_chat_images_staff_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='chat-images'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
  AND public.has_permission('manage_orders')
  AND EXISTS (
    SELECT 1 FROM public.orders o JOIN public.shop_settings s ON s.id=1 AND s.chat_enabled
    WHERE o.id=split_part(name,'/',1)::uuid
  )
);

-- Permit cleanup of an upload only while it has not become a chat message.
CREATE POLICY mala_chat_images_staff_delete_orphan ON storage.objects
FOR DELETE TO authenticated USING (
  bucket_id='chat-images'
  AND public.has_permission('manage_orders')
  AND NOT EXISTS (
    SELECT 1 FROM public.order_chat_messages m
    WHERE m.image_path=storage.objects.name
  )
);

CREATE OR REPLACE FUNCTION public.send_customer_chat_image(
  p_order_id uuid, p_tracking_token text, p_message text, p_image_path text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_order jsonb;
  v_hours integer;
  v_message text := nullif(btrim(coalesce(p_message,'')),'');
BEGIN
  IF p_image_path IS NULL OR p_image_path !~* (
      '^'||p_order_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
    ) OR char_length(coalesce(p_message,''))>1000 THEN
    RAISE EXCEPTION 'ข้อมูลภาพแชทไม่ถูกต้อง';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-images' AND name=p_image_path) THEN
    RAISE EXCEPTION 'ไม่พบรูปภาพแชท';
  END IF;
  v_order := public.track_order(p_order_id,p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN
    RAISE EXCEPTION 'ไม่พบออเดอร์หรือรหัสติดตามไม่ถูกต้อง';
  END IF;
  SELECT chat_after_close_hours INTO v_hours FROM public.shop_settings WHERE id=1 AND chat_enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'ร้านปิดแชท'; END IF;
  IF v_order->>'order_status' IN ('completed','cancelled') AND EXISTS (
    SELECT 1 FROM public.orders o WHERE o.id=p_order_id
      AND now()-coalesce(o.delivery_completed_at,o.completed_at,o.cancelled_at,o.created_at)
        > make_interval(hours=>coalesce(v_hours,48))
  ) THEN RAISE EXCEPTION 'หมดเวลาแชทของออเดอร์นี้แล้ว'; END IF;
  INSERT INTO public.order_chat_messages(order_id,sender_type,message,image_path)
  VALUES(p_order_id,'customer',v_message,p_image_path);
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.send_customer_chat_image(uuid,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.send_customer_chat_image(uuid,text,text,text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.send_staff_chat_image(
  p_order_id uuid, p_message text, p_image_path text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_hours integer;
  v_message text := nullif(btrim(coalesce(p_message,'')),'');
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_permission('manage_orders') THEN
    RAISE EXCEPTION 'ไม่มีสิทธิ์ส่งภาพแชท';
  END IF;
  IF p_image_path IS NULL OR p_image_path !~* (
      '^'||p_order_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
    ) OR char_length(coalesce(p_message,''))>1000 THEN
    RAISE EXCEPTION 'ข้อมูลภาพแชทไม่ถูกต้อง';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='chat-images' AND name=p_image_path) THEN
    RAISE EXCEPTION 'ไม่พบรูปภาพแชท';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.orders o JOIN public.shop_settings s ON s.id=1
    WHERE o.id=p_order_id AND s.chat_enabled AND (
      o.order_status NOT IN ('completed','cancelled') OR
      now()-coalesce(o.delivery_completed_at,o.completed_at,o.cancelled_at,o.created_at)
        <= make_interval(hours=>coalesce(s.chat_after_close_hours,48))
    )
  ) THEN RAISE EXCEPTION 'ไม่พบออเดอร์หรือหมดเวลาแชท'; END IF;
  INSERT INTO public.order_chat_messages(order_id,sender_type,staff_user_id,message,image_path)
  VALUES(p_order_id,'staff',auth.uid(),v_message,p_image_path);
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION public.send_staff_chat_image(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.send_staff_chat_image(uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.list_staff_chat_messages(p_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT public.has_permission('manage_orders') THEN
    RAISE EXCEPTION 'ไม่มีสิทธิ์ดูแชท';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.shop_settings WHERE id=1 AND chat_enabled) THEN
    RAISE EXCEPTION 'ร้านปิดแชท';
  END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id',m.id,'sender_type',m.sender_type,'message',m.message,'image_path',m.image_path,'created_at',m.created_at
    ) ORDER BY m.created_at,m.id)
    FROM public.order_chat_messages m WHERE m.order_id=p_order_id
  ),'[]'::jsonb);
END;
$function$


