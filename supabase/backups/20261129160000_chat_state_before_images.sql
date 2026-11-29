-- Snapshot from mala-tang-test before chat image attachments.
-- order_chat_messages had zero rows, storage chat-images bucket had no objects, and no such bucket existed.
-- Old staff chat reader follows:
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
      'id',m.id,'sender_type',m.sender_type,'message',m.message,'created_at',m.created_at
    ) ORDER BY m.created_at,m.id)
    FROM public.order_chat_messages m WHERE m.order_id=p_order_id
  ),'[]'::jsonb);
END;
$function$


