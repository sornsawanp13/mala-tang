-- Add a separate delivery rating without changing existing review history.
ALTER TABLE public.order_reviews
  ADD COLUMN IF NOT EXISTS delivery_rating integer;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.order_reviews'::regclass
      AND conname = 'order_reviews_delivery_rating_valid'
  ) THEN
    ALTER TABLE public.order_reviews
      ADD CONSTRAINT order_reviews_delivery_rating_valid
      CHECK (delivery_rating IS NULL OR delivery_rating BETWEEN 1 AND 5);
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_verified_order_review(
  p_order_id uuid,
  p_tracking_token text,
  p_rating integer,
  p_delivery_rating integer DEFAULT NULL,
  p_comment text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_order jsonb;
  v_staff_id uuid;
BEGIN
  IF p_rating NOT BETWEEN 1 AND 5
     OR (p_delivery_rating IS NOT NULL AND p_delivery_rating NOT BETWEEN 1 AND 5)
     OR char_length(coalesce(p_comment, '')) > 1000 THEN
    RAISE EXCEPTION 'คะแนนหรือข้อความรีวิวไม่ถูกต้อง';
  END IF;

  v_order := public.track_order(p_order_id, p_tracking_token);
  IF v_order->>'order_id' IS DISTINCT FROM p_order_id::text THEN
    RAISE EXCEPTION 'รหัสติดตามไม่ถูกต้อง';
  END IF;
  IF v_order->>'order_status' <> 'completed' THEN
    RAISE EXCEPTION 'รีวิวได้หลังออเดอร์เสร็จสิ้น';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.shop_settings WHERE id = 1 AND reviews_enabled
  ) THEN
    RAISE EXCEPTION 'ร้านปิดรับรีวิว';
  END IF;
  IF v_order->>'fulfillment_type' = 'delivery' AND p_delivery_rating IS NULL THEN
    RAISE EXCEPTION 'กรุณาให้คะแนนการจัดส่ง';
  END IF;
  IF v_order->>'fulfillment_type' <> 'delivery' AND p_delivery_rating IS NOT NULL THEN
    RAISE EXCEPTION 'ออเดอร์รับที่ร้านไม่มีคะแนนจัดส่ง';
  END IF;

  INSERT INTO public.order_reviews(order_id, rating, delivery_rating, comment)
  VALUES (p_order_id, p_rating, p_delivery_rating, nullif(btrim(p_comment), ''));

  IF p_delivery_rating IS NOT NULL THEN
    SELECT delivery_staff_id INTO v_staff_id
    FROM public.orders WHERE id = p_order_id;
    IF v_staff_id IS NOT NULL THEN
      INSERT INTO public.staff_service_reviews(order_id, staff_user_id, rating, comment)
      VALUES (p_order_id, v_staff_id, p_delivery_rating, nullif(btrim(p_comment), ''))
      ON CONFLICT (order_id, staff_user_id) DO NOTHING;
    END IF;
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_verified_order_review(uuid,text,integer,integer,text)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_verified_order_review(uuid,text,integer,integer,text)
  TO anon, authenticated;
