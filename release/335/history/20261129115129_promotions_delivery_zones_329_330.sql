-- Extend the existing promotions table and add delivery zones without replacing
-- existing orders, promotion definitions, or shop data.
ALTER TABLE public.promotions
  ADD COLUMN IF NOT EXISTS promotion_type text NOT NULL DEFAULT 'percent',
  ADD COLUMN IF NOT EXISTS channel_scope text NOT NULL DEFAULT 'both',
  ADD COLUMN IF NOT EXISTS stackable boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS coupon_required boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS usage_limit integer,
  ADD COLUMN IF NOT EXISTS usage_limit_per_customer integer,
  ADD COLUMN IF NOT EXISTS maximum_discount numeric,
  ADD COLUMN IF NOT EXISTS buy_quantity integer,
  ADD COLUMN IF NOT EXISTS reward_quantity integer,
  ADD COLUMN IF NOT EXISTS reward_product_id uuid REFERENCES public.products(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS bundle_price numeric,
  ADD COLUMN IF NOT EXISTS target_product_ids uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS target_category_ids uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS weekdays integer[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS daily_start time,
  ADD COLUMN IF NOT EXISTS daily_end time,
  ADD COLUMN IF NOT EXISTS delivery_discount numeric,
  ADD COLUMN IF NOT EXISTS delivery_free boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

DO $$
BEGIN
  ALTER TABLE public.promotions ADD CONSTRAINT promotions_type_valid
    CHECK (promotion_type IN (
      'percent','fixed','minimum_amount','minimum_weight','buy_x_get_y',
      'bundle','product','category','schedule','delivery'
    ));
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.promotions ADD CONSTRAINT promotions_channel_valid
    CHECK (channel_scope IN ('online','pos','both'));
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.promotions ADD CONSTRAINT promotions_limits_valid
    CHECK ((usage_limit IS NULL OR usage_limit > 0)
      AND (usage_limit_per_customer IS NULL OR usage_limit_per_customer > 0)
      AND (maximum_discount IS NULL OR maximum_discount >= 0)
      AND (buy_quantity IS NULL OR buy_quantity > 0)
      AND (reward_quantity IS NULL OR reward_quantity > 0)
      AND (bundle_price IS NULL OR bundle_price >= 0)
      AND (delivery_discount IS NULL OR delivery_discount >= 0));
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS public.promotion_redemptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  promotion_id uuid NOT NULL REFERENCES public.promotions(id),
  order_id uuid NOT NULL REFERENCES public.orders(id),
  customer_key_hash text,
  channel text NOT NULL CHECK (channel IN ('online','pos')),
  discount_amount numeric NOT NULL CHECK (discount_amount >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (promotion_id, order_id)
);
ALTER TABLE public.promotion_redemptions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS promotion_redemptions_owner_read ON public.promotion_redemptions;
CREATE POLICY promotion_redemptions_owner_read ON public.promotion_redemptions
  FOR SELECT TO authenticated USING (public.is_admin());

CREATE TABLE IF NOT EXISTS public.delivery_service_zones (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 100),
  boundary jsonb NOT NULL DEFAULT '{}'::jsonb,
  delivery_fee numeric NOT NULL DEFAULT 0 CHECK (delivery_fee >= 0),
  is_active boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (jsonb_typeof(boundary) = 'array')
);
ALTER TABLE public.delivery_service_zones ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS delivery_zones_owner_manage ON public.delivery_service_zones;
CREATE POLICY delivery_zones_owner_manage ON public.delivery_service_zones
  FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

CREATE OR REPLACE FUNCTION public.delivery_zone_fee(p_latitude double precision, p_longitude double precision)
RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_zone public.delivery_service_zones%ROWTYPE;
  v_inside boolean;
  v_i integer;
  v_j integer;
  v_x1 double precision;
  v_y1 double precision;
  v_x2 double precision;
  v_y2 double precision;
  v_x double precision;
  v_y double precision;
BEGIN
  IF p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Invalid delivery coordinates';
  END IF;
  FOR v_zone IN SELECT * FROM public.delivery_service_zones WHERE is_active ORDER BY id LOOP
    v_inside := false;
    v_j := jsonb_array_length(v_zone.boundary);
    IF v_j < 3 OR v_j > 500 THEN CONTINUE; END IF;
    FOR v_i IN 0..v_j-1 LOOP
      v_x1 := (v_zone.boundary->v_i->>0)::double precision;
      v_y1 := (v_zone.boundary->v_i->>1)::double precision;
      v_x2 := (v_zone.boundary->((v_i+1)%v_j)->>0)::double precision;
      v_y2 := (v_zone.boundary->((v_i+1)%v_j)->>1)::double precision;
      IF abs(v_x1) > 90 OR abs(v_x2) > 90 OR abs(v_y1) > 180 OR abs(v_y2) > 180 THEN
        RAISE EXCEPTION 'Invalid service zone coordinates';
      END IF;
      v_x := p_latitude;
      v_y := p_longitude;
      IF ((v_y1 > v_y) <> (v_y2 > v_y))
        AND v_x < (v_x2-v_x1)*(v_y-v_y1)/nullif(v_y2-v_y1,0)+v_x1 THEN
        v_inside := NOT v_inside;
      END IF;
    END LOOP;
    IF v_inside THEN RETURN v_zone.delivery_fee; END IF;
  END LOOP;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.delivery_zone_fee(double precision,double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delivery_zone_fee(double precision,double precision) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.read_delivery_zone_quote(p_latitude double precision,p_longitude double precision)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE v_fee numeric;
BEGIN
  v_fee := public.delivery_zone_fee(p_latitude,p_longitude);
  IF v_fee IS NULL THEN RETURN jsonb_build_object('serviceable',false); END IF;
  RETURN jsonb_build_object('serviceable',true,'delivery_fee',v_fee);
END;
$$;
REVOKE ALL ON FUNCTION public.read_delivery_zone_quote(double precision,double precision) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.read_delivery_zone_quote(double precision,double precision) TO anon, authenticated;

-- Public clients can only fetch active, non-sensitive promotion display data.
CREATE OR REPLACE FUNCTION public.read_active_promotions(p_channel text DEFAULT 'online')
RETURNS SETOF jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'id',p.id,'name',p.name,'promotion_type',p.promotion_type,
    'discount_type',p.discount_type,'discount_value',p.discount_value,
    'minimum_amount',p.minimum_amount,'maximum_discount',p.maximum_discount,
    'coupon_required',p.coupon_required,'starts_at',p.starts_at,'ends_at',p.ends_at,
    'delivery_free',p.delivery_free,'delivery_discount',p.delivery_discount
  )
  FROM public.promotions p
  WHERE p.is_active AND p.starts_at <= now() AND (p.ends_at IS NULL OR p.ends_at > now())
    AND (p.channel_scope = 'both' OR p.channel_scope = p_channel)
    AND p.coupon_required = false
  ORDER BY p.starts_at DESC NULLS LAST,p.id
$$;
REVOKE ALL ON FUNCTION public.read_active_promotions(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.read_active_promotions(text) TO anon, authenticated;

-- Make the configured polygon authoritative during checkout whenever the
-- owner has created at least one active service zone.
DO $$
DECLARE
  v_definition text;
  v_original text := $old$
        v_latitude := (p_payload->>'delivery_latitude')::double precision;
        v_longitude := (p_payload->>'delivery_longitude')::double precision;
$old$;
  v_replacement text := $new$
        v_latitude := (p_payload->>'delivery_latitude')::double precision;
        v_longitude := (p_payload->>'delivery_longitude')::double precision;
        IF EXISTS (SELECT 1 FROM public.delivery_service_zones WHERE is_active) THEN
          v_delivery_fee := public.delivery_zone_fee(v_latitude,v_longitude);
          IF v_delivery_fee IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';
          END IF;
        END IF;
$new$;
BEGIN
  v_definition := pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure);
  IF position(v_original IN v_definition) > 0 THEN
    EXECUTE replace(v_definition,v_original,v_replacement);
  ELSIF position(v_replacement IN v_definition) = 0 THEN
    RAISE EXCEPTION 'Could not safely add delivery-zone validation to checkout';
  END IF;
END $$;
