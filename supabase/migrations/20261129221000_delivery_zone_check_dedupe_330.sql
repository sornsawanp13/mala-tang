-- Remove redundant duplicate delivery-zone polygon checks without changing validation behavior.
DO $migration$
DECLARE
  v_definition text;
  v_single text := $single$        IF EXISTS (SELECT 1 FROM public.delivery_service_zones WHERE is_active) THEN
          v_delivery_fee := public.delivery_zone_fee(v_latitude,v_longitude);
          IF v_delivery_fee IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';
          END IF;
        END IF;$single$;
  v_duplicate text := v_single || chr(10) || v_single || chr(10) || v_single;
BEGIN
  v_definition := replace(pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure), chr(13)||chr(10), chr(10));
  IF position(v_duplicate IN v_definition) > 0 THEN
    EXECUTE replace(v_definition, v_duplicate, v_single);
  ELSIF position(v_single IN v_definition) = 0 THEN
    RAISE EXCEPTION 'Could not find the expected delivery-zone validation block';
  END IF;
END
$migration$;

