CREATE OR REPLACE FUNCTION public.read_delivery_zone_quote(p_latitude double precision,p_longitude double precision)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_fee numeric;
  v_zones_enabled boolean;
BEGIN
  IF p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Invalid delivery coordinates';
  END IF;
  SELECT EXISTS(SELECT 1 FROM public.delivery_service_zones WHERE is_active) INTO v_zones_enabled;
  IF NOT v_zones_enabled THEN
    SELECT delivery_fee INTO v_fee FROM public.shop_settings WHERE id=1;
    RETURN jsonb_build_object('serviceable',true,'delivery_fee',coalesce(v_fee,0),'zone_configured',false);
  END IF;
  v_fee:=public.delivery_zone_fee(p_latitude,p_longitude);
  IF v_fee IS NULL THEN RETURN jsonb_build_object('serviceable',false,'zone_configured',true); END IF;
  RETURN jsonb_build_object('serviceable',true,'delivery_fee',v_fee,'zone_configured',true);
END;
$$;
REVOKE ALL ON FUNCTION public.read_delivery_zone_quote(double precision,double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.read_delivery_zone_quote(double precision,double precision) TO anon, authenticated;
