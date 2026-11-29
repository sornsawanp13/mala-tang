CREATE OR REPLACE FUNCTION public.insert_customer_order_326(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_calc jsonb;
  v_bowl jsonb;
  v_calc_bowl jsonb;
  v_item jsonb;
  v_sauce jsonb;
  v_part jsonb;
  v_food record;
  v_recipe record;
  v_part_food record;
  v_settings record;

  v_order_id uuid;
  v_order_number text;
  v_bowl_id uuid;
  v_key uuid;
  v_payment text;
  v_name text;
  v_phone text;
  v_method text;
  v_soup text;
  v_spice text;

  v_bowl_no integer := 0;
  v_cup_no integer := 0;
  v_grams integer;
  v_recipe_id bigint;
  v_part_id bigint;
  v_spoons numeric;
  v_cup_spoons numeric;
  v_cup_price numeric;
  v_part_price numeric;
  v_sauce_name text;
  v_sauce_type text;
  v_details jsonb;
  v_result jsonb;
BEGIN
  IF jsonb_array_length(p_payload->'bowls') > 0 THEN
    PERFORM public.validate_multi_bowl_payload(p_payload);
  END IF;

  v_payment := p_payload ->> 'payment_method';
  IF v_payment IS NULL
     OR v_payment NOT IN ('cash', 'promptpay', 'cod')
  THEN
    RAISE EXCEPTION 'Invalid payment method';
  END IF;

  v_name := NULLIF(
    pg_catalog.btrim(p_payload ->> 'customer_name'), ''
  );
  v_phone := NULLIF(
    pg_catalog.btrim(p_payload ->> 'customer_phone'), ''
  );

  IF pg_catalog.length(COALESCE(v_name, '')) > 100
     OR pg_catalog.length(COALESCE(v_phone, '')) > 30
  THEN
    RAISE EXCEPTION 'Invalid customer details';
  END IF;

  IF COALESCE(p_payload ->> 'idempotency_key', '')
     !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  THEN
    RAISE EXCEPTION 'Valid idempotency_key required';
  END IF;

  v_key := (p_payload ->> 'idempotency_key')::uuid;

  -- Lock เฉพาะรหัสคำขอนี้ ป้องกันคำขอพร้อมกัน
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_key::text, 0)
  );

  SELECT id
  INTO v_order_id
  FROM public.orders
  WHERE idempotency_key = v_key;

  IF FOUND THEN
    SELECT pg_catalog.jsonb_build_object(
      'success', true,
      'order_id', o.id,
      'order_number', o.order_number,
      'total_weight', o.total_weight,
      'total_amount', o.total_amount,
      'payment_method', o.payment_method,
      'payment_status', o.payment_status,
      'duplicate', true
    )
    INTO v_result
    FROM public.orders o
    WHERE o.id = v_order_id;

    RETURN v_result;
  END IF;

  -- ตรวจสอบและคำนวณจากราคาฐานข้อมูล
  v_calc := CASE WHEN jsonb_array_length(p_payload->'bowls') > 0
    THEN public.calculate_multi_bowl_total(p_payload)
    ELSE '{"total_weight":0,"total_amount":0,"food_amount":0,"sauce_amount":0,"bowls":[]}'::jsonb END;

  IF (v_calc ->> 'total_amount')::numeric > 100000 THEN
    RAISE EXCEPTION 'Order amount limit exceeded';
  END IF;

  SELECT *
  INTO v_settings
  FROM public.sauce_settings
  WHERE id = 1;

  IF NOT FOUND AND jsonb_array_length(p_payload->'bowls') > 0 THEN
    RAISE EXCEPTION 'Sauce settings missing';
  END IF;

  -- ตรวจสอบซุปทุกถ้วยก่อนบันทึก
  FOR v_bowl IN
    SELECT value
    FROM pg_catalog.jsonb_array_elements(p_payload -> 'bowls')
  LOOP
    PERFORM public.validate_bowl_soup(
      v_bowl ->> 'cooking_method',
      v_bowl ->> 'soup_name'
    );
  END LOOP;

  v_order_id := gen_random_uuid();
  v_order_number := public.generate_multi_bowl_order_number();

  INSERT INTO public.orders (
    id, order_number, customer_name, customer_phone,
    soup_name, spice_level, total_weight, total_amount,
    payment_method, payment_status, order_status,
    idempotency_key, cod_payment_type, fulfillment_type, acceptance_required
  )
  VALUES (
    v_order_id, v_order_number, v_name, v_phone,
    NULL, NULL,
    (v_calc ->> 'total_weight')::integer,
    (v_calc ->> 'total_amount')::numeric,
    v_payment, 'pending', 'pending', v_key,
    p_payload->>'cod_payment_type', p_payload->>'fulfillment_type', true
  );

  FOR v_bowl, v_calc_bowl IN
    SELECT b.value, c.value
    FROM pg_catalog.jsonb_array_elements(p_payload -> 'bowls')
      WITH ORDINALITY AS b(value, n)
    JOIN pg_catalog.jsonb_array_elements(v_calc -> 'bowls')
      WITH ORDINALITY AS c(value, n)
      USING (n)
    ORDER BY b.n
  LOOP
    v_bowl_no := v_bowl_no + 1;
    v_bowl_id := gen_random_uuid();
    v_method := v_bowl ->> 'cooking_method';
    v_soup := v_bowl ->> 'soup_name';
    v_spice := NULLIF(
      pg_catalog.btrim(v_bowl ->> 'spice_level'), ''
    );

    IF pg_catalog.length(COALESCE(v_spice, '')) > 50 THEN
      RAISE EXCEPTION 'Invalid spice level';
    END IF;

    
      IF p_payload ->> 'acceptance_required' = 'true'
         OR EXISTS (
           SELECT 1
           FROM public.shop_settings
           WHERE id = 1
             AND require_order_acceptance = true
         )
      THEN
        PERFORM public.validate_bowl_spice(
          v_method, v_soup, v_spice
        );
      END IF;

      INSERT INTO public.order_bowls (
      
      id, order_id, bowl_number, cooking_method,
      soup_name, spice_level, total_weight, total_amount
    )
    VALUES (
      v_bowl_id, v_order_id, v_bowl_no, v_method,
      v_soup, v_spice,
      (v_calc_bowl ->> 'total_weight')::integer,
      (v_calc_bowl ->> 'total_amount')::numeric
    );

    -- บันทึกวัตถุดิบแยกตามถ้วย
    FOR v_item IN
      SELECT value
      FROM pg_catalog.jsonb_array_elements(v_bowl -> 'items')
    LOOP
      v_grams := (v_item ->> 'weight_grams')::integer;

      SELECT name, price_per_100g
      INTO v_food
      FROM public.ingredients
      WHERE id = (v_item ->> 'ingredient_id')::uuid
        AND is_available = true;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Ingredient unavailable';
      END IF;

      INSERT INTO public.order_items (
        order_id, bowl_id, ingredient_id, ingredient_name,
        weight_grams, price
      )
      VALUES (
        v_order_id, v_bowl_id, (v_item ->> 'ingredient_id')::uuid, v_food.name,
        v_grams,
        pg_catalog.round(
          v_grams * v_food.price_per_100g / 100, 2
        )
      );
    END LOOP;

    -- บันทึกน้ำจิ้มแยกตามถ้วย
    FOR v_sauce IN
      SELECT value
      FROM pg_catalog.jsonb_array_elements(
        COALESCE(v_bowl -> 'sauces', '[]'::jsonb)
      )
    LOOP
      v_cup_no := v_cup_no + 1;
      v_sauce_type := v_sauce ->> 'type';
      v_cup_spoons := 0;
      v_details := '[]'::jsonb;

      IF v_sauce_type = 'recipe' THEN
        v_recipe_id := (v_sauce ->> 'recipe_id')::bigint;

        SELECT name
        INTO v_recipe
        FROM public.sauce_recipes
        WHERE id = v_recipe_id
          AND is_available = true;

        IF NOT FOUND THEN
          RAISE EXCEPTION 'Recipe unavailable';
        END IF;

        v_sauce_name := v_recipe.name;
        v_cup_price :=
          public.calculate_recipe_sauce_total(v_recipe_id);

      ELSIF v_sauce_type = 'custom' THEN
        v_sauce_name := 'น้ำจิ้มผสมเอง';
        v_cup_price := v_settings.custom_cup_price
          + public.calculate_custom_sauce_total(
              v_sauce -> 'ingredients'
            );

        FOR v_part IN
          SELECT value
          FROM pg_catalog.jsonb_array_elements(
            v_sauce -> 'ingredients'
          )
        LOOP
          v_part_id :=
            (v_part ->> 'ingredient_id')::bigint;
          v_spoons := (v_part ->> 'spoons')::numeric;

          SELECT name, price_per_spoon
          INTO v_part_food
          FROM public.sauce_ingredients
          WHERE id = v_part_id
            AND is_available = true;

          IF NOT FOUND THEN
            RAISE EXCEPTION 'Sauce ingredient unavailable';
          END IF;

          v_part_price := pg_catalog.round(
            v_spoons * v_part_food.price_per_spoon, 2
          );

          v_cup_spoons := v_cup_spoons + v_spoons;

          v_details := v_details ||
            pg_catalog.jsonb_build_array(
              pg_catalog.jsonb_build_object(
                'ingredient_id', v_part_id,
                'name', v_part_food.name,
                'spoons', v_spoons,
                'price', v_part_price
              )
            );
        END LOOP;
      ELSE
        RAISE EXCEPTION 'Invalid sauce type';
      END IF;

      v_cup_price := public.get_sauce_cup_price(
      v_cup_no, v_cup_price
    );

    INSERT INTO public.order_sauces (
        order_id, bowl_id, cup_number,
        sauce_type, sauce_name, ingredients,
        total_spoons, price
      )
      VALUES (
        v_order_id, v_bowl_id, v_cup_no,
        v_sauce_type, v_sauce_name, v_details,
        v_cup_spoons, pg_catalog.round(v_cup_price, 2)
      );
    END LOOP;
  END LOOP;

  RETURN pg_catalog.jsonb_build_object(
    'success', true,
    'order_id', v_order_id,
    'order_number', v_order_number,
    'bowl_count', v_bowl_no,
    'total_weight', (v_calc ->> 'total_weight')::integer,
    'food_amount', (v_calc ->> 'food_amount')::numeric,
    'sauce_amount', (v_calc ->> 'sauce_amount')::numeric,
    'total_amount', (v_calc ->> 'total_amount')::numeric,
    'sauce_cups', v_cup_no,
    'payment_method', v_payment,
    'payment_status', 'pending',
    'duplicate', false
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.insert_customer_order_326(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.insert_customer_order_326(jsonb) TO service_role;

CREATE OR REPLACE FUNCTION public.read_customer_catalog_326()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'weighted_sales', s.weighted_sales, 'show_images', s.show_images,
    'product_sales', s.product_sales, 'product_only', s.product_only, 'mixed_sales', s.mixed_sales,
    'categories', coalesce((
      SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name) ORDER BY c.sort_order, c.name, c.id)
      FROM public.product_categories c WHERE c.is_active
    ), '[]'::jsonb),
    'products', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', p.id, 'category_id', p.category_id, 'name', p.name,
        'unit_name', p.unit_name, 'price', p.price, 'image_url', p.image_url,
        'sold_out', coalesce(p.stock_quantity <= 0, false)
      ) ORDER BY p.name, p.id)
      FROM public.products p
      WHERE s.product_sales AND p.is_available AND (
        p.category_id IS NULL OR EXISTS (
          SELECT 1 FROM public.product_categories c WHERE c.id = p.category_id AND c.is_active
        )
      )
    ), '[]'::jsonb)
  ) FROM public.sales_configuration s WHERE s.id = 1
$$;
REVOKE ALL ON FUNCTION public.read_customer_catalog_326() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.read_customer_catalog_326() TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.track_customer_order_326(p_order_id uuid, p_tracking_token text)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT tracked || jsonb_build_object('products', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.product_name, 'quantity', p.quantity, 'unit_price', p.unit_price
    ) ORDER BY p.id)
    FROM public.order_product_items p WHERE p.order_id = p_order_id
  ), '[]'::jsonb))
  FROM (SELECT public.track_order(p_order_id, p_tracking_token) AS tracked) t
  WHERE tracked->>'order_id' = p_order_id::text
$$;
REVOKE ALL ON FUNCTION public.track_customer_order_326(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.track_customer_order_326(uuid, text) TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.create_customer_order_326(p_payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_key uuid := (p_payload->>'idempotency_key')::uuid;
  v_token text := p_payload->>'request_token';
  v_token_hash text := encode(extensions.digest(v_token, 'sha256'), 'hex');
  v_payload_hash text := encode(extensions.digest((p_payload - 'request_token')::text, 'sha256'), 'hex');
  v_products jsonb := coalesce(p_payload->'products', '[]'::jsonb);
  v_bowls jsonb := p_payload->'bowls';
  v_fulfillment text := coalesce(p_payload->>'fulfillment_type', 'pickup');
  v_payment text := p_payload->>'payment_method';
  v_cod text := p_payload->>'cod_payment_type';
  v_existing public.order_v5_requests%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_config public.sales_configuration%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_line record;
  v_result jsonb;
  v_product_total numeric := 0;
BEGIN
  IF v_key IS NULL OR v_token IS NULL OR v_token !~ '^[a-f0-9]{64}$' THEN
    RAISE EXCEPTION 'Invalid request credentials';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_key::text, 0));

  SELECT * INTO v_existing FROM public.order_v5_requests WHERE request_key = v_key;
  IF FOUND THEN
    IF v_existing.token_hash IS DISTINCT FROM v_token_hash
      OR v_existing.payload_hash IS DISTINCT FROM v_payload_hash THEN
      RAISE EXCEPTION 'Request verification failed';
    END IF;
    SELECT * INTO STRICT v_order FROM public.orders WHERE id = v_existing.order_id;
  ELSE
    IF jsonb_typeof(v_products) IS DISTINCT FROM 'array'
      OR jsonb_typeof(v_bowls) IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ข้อมูลตะกร้าไม่ถูกต้อง';
    END IF;
    IF jsonb_array_length(v_products) > 40 OR jsonb_array_length(v_bowls) > 10
      OR jsonb_array_length(v_products) + jsonb_array_length(v_bowls) = 0 THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'จำนวนรายการในตะกร้าไม่ถูกต้อง';
    END IF;
    IF v_fulfillment NOT IN ('pickup', 'delivery') OR v_payment IS NULL
      OR v_payment NOT IN ('cash', 'promptpay', 'cod')
      OR (v_payment = 'cash' AND v_fulfillment = 'delivery')
      OR (v_payment = 'cod' AND coalesce(v_cod, '') NOT IN ('cash', 'promptpay'))
      OR (v_payment <> 'cod' AND v_cod IS NOT NULL) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'วิธีรับอาหารหรือชำระเงินไม่ถูกต้อง';
    END IF;

    SELECT * INTO STRICT v_config FROM public.sales_configuration WHERE id = 1 FOR SHARE;
    IF (jsonb_array_length(v_bowls) > 0 AND NOT v_config.weighted_sales)
      OR (jsonb_array_length(v_products) > 0 AND (
        NOT v_config.product_sales OR
        CASE WHEN jsonb_array_length(v_bowls) > 0 THEN NOT v_config.mixed_sales ELSE NOT v_config.product_only END
      )) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ร้านยังไม่เปิดรับการขายรูปแบบนี้';
    END IF;

    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_products) AS p(value)
      WHERE coalesce(p.value->>'product_id', '') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        OR jsonb_typeof(p.value->'quantity') IS DISTINCT FROM 'number'
        OR coalesce(p.value->>'quantity', '') !~ '^[1-9][0-9]?$'
    ) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'จำนวนสินค้าแต่ละรายการต้องอยู่ระหว่าง 1 ถึง 99';
    END IF;

    BEGIN
      v_result := public.insert_customer_order_326(
        p_payload || jsonb_build_object('acceptance_required', true, 'fulfillment_type', v_fulfillment)
      );
      IF (v_result->>'duplicate')::boolean THEN
        RAISE EXCEPTION 'Request key unavailable';
      END IF;

      -- Match the order of stock locks in reserve_v5_stock.
      PERFORM i.id FROM public.ingredients i
      WHERE i.id IN (SELECT ingredient_id FROM public.order_items WHERE order_id = (v_result->>'order_id')::uuid)
      ORDER BY i.id FOR UPDATE;

      FOR v_line IN
        SELECT (p.value->>'product_id')::uuid AS id, sum((p.value->>'quantity')::integer) AS quantity
        FROM jsonb_array_elements(v_products) AS p(value) GROUP BY 1 ORDER BY 1
      LOOP
        SELECT * INTO v_product FROM public.products p WHERE p.id = v_line.id FOR UPDATE;
        IF NOT FOUND OR NOT v_product.is_available OR (
          v_product.category_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.product_categories c WHERE c.id = v_product.category_id AND c.is_active
          )
        ) THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สินค้าบางรายการปิดขายแล้ว กรุณาตรวจสอบตะกร้า';
        END IF;
        IF v_line.quantity > 99 OR v_product.stock_quantity < v_line.quantity THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สินค้าบางรายการมีสต็อกไม่พอ กรุณาลดจำนวน';
        END IF;
        INSERT INTO public.order_product_items (order_id, product_id, product_name, quantity, unit_price)
        VALUES ((v_result->>'order_id')::uuid, v_product.id, v_product.name, v_line.quantity, v_product.price);
        v_product_total := v_product_total + v_product.price * v_line.quantity;
      END LOOP;

      IF (v_result->>'total_amount')::numeric + v_product_total > 100000 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ยอดออเดอร์เกินวงเงินต่อรายการ';
      END IF;
      UPDATE public.orders
      SET total_amount = total_amount + v_product_total, tracking_token_hash = v_token_hash
      WHERE id = (v_result->>'order_id')::uuid RETURNING * INTO STRICT v_order;

      -- Existing triggers reserve all order items and capture their costs together.
      INSERT INTO public.order_v5_requests (request_key, order_id, payload_hash, token_hash)
      VALUES (v_key, v_order.id, v_payload_hash, v_token_hash);
    EXCEPTION WHEN raise_exception THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สั่งซื้อไม่ได้ กรุณาตรวจสอบสินค้า สต็อก และช่องทางชำระเงิน';
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true, 'order_id', v_order.id, 'order_number', v_order.order_number,
    'total_amount', v_order.total_amount, 'total_weight', v_order.total_weight,
    'payment_method', v_order.payment_method, 'payment_status', v_order.payment_status,
    'order_status', v_order.order_status, 'tracking_token', v_token,
    'waiting_for_acceptance', v_order.accepted_at IS NULL AND v_order.order_status = 'pending'
  );
END;
$$;
REVOKE ALL ON FUNCTION public.create_customer_order_326(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer_order_326(jsonb) TO service_role;

-- Staff can see product lines only for orders they can already read through RLS.
CREATE POLICY customer_order_326_staff_product_lines
ON public.order_product_items FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_id));

CREATE OR REPLACE FUNCTION public.shop_order_profit_326(p_start date, p_end date)
RETURNS TABLE(
  order_id uuid, order_number text, order_date timestamptz, revenue numeric,
  recorded_cost numeric, gross_profit numeric, cost_complete boolean, recorded_gross_profit numeric
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT r.order_id, r.order_number, r.order_date, r.revenue, r.recorded_cost, r.gross_profit, r.cost_complete,
    CASE WHEN s.food_product_cost_complete AND NOT r.cost_complete THEN r.revenue - r.recorded_cost END
  FROM public.shop_order_profit(p_start, p_end) r
  LEFT JOIN public.order_cost_snapshots s ON s.order_id = r.order_id
  ORDER BY r.order_date DESC
$$;
REVOKE ALL ON FUNCTION public.shop_order_profit_326(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.shop_order_profit_326(date, date) TO authenticated;
