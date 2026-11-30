-- Do not accept delivery orders until the owner has defined an active service area.
-- This keeps the checkout RPC consistent with the customer-side zone check.
DO $migration$
DECLARE
  v_definition text;
  v_declaration text;
  v_zone_guard text;
  v_replacement text;
BEGIN
  v_definition := replace(
    pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure),
    chr(13)||chr(10), chr(10)
  );
  v_declaration := '  v_delivery_fee numeric := 0;';
  IF position(v_declaration IN v_definition)=0 THEN
    RAISE EXCEPTION 'Could not find delivery fee declaration';
  END IF;
  v_definition := replace(v_definition, v_declaration,
    v_declaration||chr(10)||'  v_active_zone_count integer;');

  v_zone_guard := $old$
        IF EXISTS (SELECT 1 FROM public.delivery_service_zones WHERE is_active) THEN
          v_delivery_fee := public.delivery_zone_fee(v_latitude,v_longitude);
          IF v_delivery_fee IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';
          END IF;
        END IF;
$old$;
  v_replacement := $new$
        SELECT count(*) INTO v_active_zone_count FROM public.delivery_service_zones WHERE is_active;
        IF v_active_zone_count=0 THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ร้านยังไม่ได้กำหนดพื้นที่จัดส่ง';
        END IF;
        v_delivery_fee := public.delivery_zone_fee(v_latitude,v_longitude);
        IF v_delivery_fee IS NULL THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';
        END IF;
$new$;
  IF position(v_zone_guard IN v_definition)=0 THEN
    RAISE EXCEPTION 'Could not find the expected delivery-zone validation block';
  END IF;
  v_definition := replace(v_definition,v_zone_guard,v_replacement);
  EXECUTE v_definition;
END;
$migration$;
