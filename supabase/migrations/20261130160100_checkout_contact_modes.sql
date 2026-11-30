create table public.checkout_contact_rules (
  channel text primary key check(channel in ('dine_in','takeaway','pos')),
  name_mode text not null check(name_mode in ('hidden','optional','required')),
  phone_mode text not null check(phone_mode in ('hidden','optional','required'))
);
insert into public.checkout_contact_rules values ('dine_in','optional','optional'),('takeaway','optional','optional'),('pos','hidden','hidden');
alter table public.checkout_contact_rules enable row level security;
revoke all on public.checkout_contact_rules from public,anon,authenticated;
grant select on public.checkout_contact_rules to anon,authenticated;
grant update(name_mode,phone_mode) on public.checkout_contact_rules to authenticated;
create policy contact_rules_read on public.checkout_contact_rules for select using(true);
create policy contact_rules_owner on public.checkout_contact_rules for update to authenticated using(public.is_admin()) with check(public.is_admin());
alter table public.orders add column order_service text check(order_service in ('takeaway','dine_in','pos','delivery'));
create function public.validate_checkout_contact(channel_arg text, name_arg text, phone_arg text)
returns void language plpgsql set search_path='' as $$
declare r public.checkout_contact_rules%rowtype;
n text:=coalesce(btrim(name_arg),''); p text:=coalesce(btrim(phone_arg),'');
begin
 select * into strict r from public.checkout_contact_rules where channel=channel_arg for share;
 if r.name_mode='required' and n='' then raise exception 'กรุณากรอกชื่อ'; end if;
 if r.phone_mode='required' and p='' then raise exception 'กรุณากรอกเบอร์โทรศัพท์'; end if;
 if (r.name_mode='hidden' and n<>'') or (r.phone_mode='hidden' and p<>'') then raise exception 'ตั้งค่าช่องข้อมูลเปลี่ยนแล้ว กรุณาตรวจสอบอีกครั้ง'; end if;
 if length(n)>100 then raise exception 'ชื่อยาวเกินกำหนด'; end if;
 if p<>'' and (p !~ '^\+?[0-9 ().-]{8,30}$' or length(regexp_replace(p,'[^0-9]','','g')) not between 8 and 15) then raise exception 'กรุณาตรวจสอบเบอร์โทรศัพท์'; end if;
end $$;
revoke all on function public.validate_checkout_contact(text,text,text) from public,anon,authenticated;
create function public.pos_checkout_contact(p_shift uuid,p_key uuid,p_bowls jsonb,p_products jsonb,p_received numeric,p_expected_total numeric,p_payment_method text,p_promotion_code text,p_name text,p_phone text)
returns jsonb language plpgsql security invoker set search_path='' as $$
begin
 perform set_config('mala.checkout_name',coalesce(btrim(p_name),''),true),set_config('mala.checkout_phone',coalesce(btrim(p_phone),''),true);
 return public.pos_create_sale_329(p_shift,p_key,p_bowls,p_products,p_received,p_expected_total,p_payment_method,p_promotion_code);
end $$;
revoke all on function public.pos_checkout_contact(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text,text,text) from public,anon;
grant execute on function public.pos_checkout_contact(uuid,uuid,jsonb,jsonb,numeric,numeric,text,text,text,text) to authenticated;
CREATE OR REPLACE FUNCTION public.create_customer_order_326(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
  v_delivery_fee numeric := 0;
  v_active_zone_count integer;
  v_promotion jsonb;
  v_promotion_code text;
  v_promotion_id uuid;
  v_promotion_ids uuid[];
  v_discount numeric := 0;
  v_subtotal numeric := 0;
  v_gift record;
  v_require_gps boolean := true;
  v_latitude double precision;
  v_longitude double precision;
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
    IF v_fulfillment='pickup' THEN
      IF coalesce(p_payload->>'order_service','takeaway') NOT IN ('dine_in','takeaway') THEN RAISE EXCEPTION 'รูปแบบรับอาหารไม่ถูกต้อง'; END IF;
      perform public.validate_checkout_contact(coalesce(p_payload->>'order_service','takeaway'),p_payload->>'customer_name',p_payload->>'customer_phone');
    END IF;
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
    IF v_fulfillment = 'delivery' THEN
      SELECT require_delivery_gps, delivery_fee
        INTO v_require_gps, v_delivery_fee
        FROM public.shop_settings WHERE id = 1 FOR SHARE;
      v_delivery_fee := coalesce(v_delivery_fee, 0);
      IF char_length(btrim(coalesce(p_payload->>'customer_name',''))) NOT BETWEEN 2 AND 100 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'กรุณาระบุชื่อผู้รับ 2–100 ตัวอักษร';
      END IF;
      IF btrim(coalesce(p_payload->>'customer_phone','')) !~ '^\+?[0-9[:space:]().-]{8,30}$'
         OR char_length(regexp_replace(coalesce(p_payload->>'customer_phone',''), '[^0-9]', '', 'g')) NOT BETWEEN 8 AND 15 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'กรุณาระบุเบอร์โทรศัพท์ที่ติดต่อได้';
      END IF;
      IF nullif(btrim(p_payload->>'delivery_address'), '') IS NULL
         OR length(p_payload->>'delivery_address') > 500
         OR length(coalesce(p_payload->>'delivery_note','')) > 500 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'กรุณาระบุที่อยู่จัดส่ง';
      END IF;
      IF coalesce(p_payload->>'delivery_latitude','') !~ '^-?[0-9]+(\.[0-9]+)?$'
         OR coalesce(p_payload->>'delivery_longitude','') !~ '^-?[0-9]+(\.[0-9]+)?$' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'กรุณาระบุตำแหน่ง GPS';
      ELSE
        v_latitude := (p_payload->>'delivery_latitude')::double precision;
        v_longitude := (p_payload->>'delivery_longitude')::double precision;
        SELECT count(*) INTO v_active_zone_count FROM public.delivery_service_zones WHERE is_active;
        IF v_active_zone_count=0 THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ร้านยังไม่ได้กำหนดพื้นที่จัดส่ง';
        END IF;
        v_delivery_fee := public.delivery_zone_fee(v_latitude,v_longitude);
        IF v_delivery_fee IS NULL THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง';
        END IF;
        IF v_latitude NOT BETWEEN -90 AND 90 OR v_longitude NOT BETWEEN -180 AND 180 THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'พิกัด GPS ไม่ถูกต้อง';
        END IF;
      END IF;
    END IF;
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

    IF EXISTS (
      SELECT 1 FROM jsonb_array_elements(v_products) AS p(value)
      WHERE (p.value ? 'note' AND jsonb_typeof(p.value->'note') NOT IN ('string','null'))
        OR char_length(coalesce(p.value->>'note','')) > 200
    ) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'หมายเหตุสินค้าแต่ละรายการต้องไม่เกิน 200 ตัวอักษร';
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
        WITH lines AS (
          SELECT (p.value->>'product_id')::uuid AS id,
            nullif(regexp_replace(coalesce(p.value->>'note',''), '^[[:space:]]+|[[:space:]]+$', '', 'g'), '') AS note,
            (p.value->>'quantity')::integer AS quantity
          FROM jsonb_array_elements(v_products) AS p(value)
        ), grouped AS (
          SELECT id, note, sum(quantity) AS quantity FROM lines GROUP BY id, note
        )
        SELECT id, note, quantity, sum(quantity) OVER (PARTITION BY id) AS product_quantity
        FROM grouped ORDER BY id, note
      LOOP
        SELECT * INTO v_product FROM public.products p WHERE p.id = v_line.id FOR UPDATE;
        IF NOT FOUND OR NOT v_product.is_available OR (
          v_product.category_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.product_categories c WHERE c.id = v_product.category_id AND c.is_active
          )
        ) THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สินค้าบางรายการปิดขายแล้ว กรุณาตรวจสอบตะกร้า';
        END IF;
        IF v_line.product_quantity > 99 OR v_product.stock_quantity < v_line.product_quantity THEN
          RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สินค้าบางรายการมีสต็อกไม่พอ กรุณาลดจำนวน';
        END IF;
        INSERT INTO public.order_product_items (order_id, product_id, product_name, quantity, unit_price, note)
        VALUES ((v_result->>'order_id')::uuid, v_product.id, v_product.name, v_line.quantity, v_product.price, v_line.note);
        v_product_total := v_product_total + v_product.price * v_line.quantity;
      END LOOP;

      v_subtotal := (v_result->>'total_amount')::numeric + v_product_total;
      v_promotion_code := nullif(btrim(p_payload->>'promotion_code'),'');
      IF v_promotion_code IS NULL AND NOT EXISTS(
        SELECT 1 FROM public.shop_settings WHERE id=1 AND promotions_enabled IS TRUE) THEN
        v_promotion := jsonb_build_object('valid',true,'promotion_id',NULL,'promotion_ids','[]'::jsonb,
          'code',NULL,'discount_amount',0,'gift_retail_amount',0,'gifts','[]'::jsonb,
          'subtotal_amount',v_subtotal,'net_amount',v_subtotal+v_delivery_fee,'applied_promotions','[]'::jsonb);
      ELSIF v_promotion_code IS NULL THEN
        v_promotion := public.quote_promotion_cart_329(NULL,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      ELSE
        PERFORM 1 FROM public.promotions WHERE upper(code)=upper(v_promotion_code) FOR UPDATE;
        v_promotion := public.quote_promotion_cart_329(v_promotion_code,'online',v_subtotal,
          coalesce((v_result->>'total_weight')::integer,0),v_delivery_fee,
          p_payload->>'customer_phone',v_products);
      END IF;
      IF coalesce((v_promotion->>'valid')::boolean,false) IS NOT TRUE THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = coalesce(v_promotion->>'message','ใช้โปรโมชั่นไม่ได้');
      END IF;
      v_promotion_id := nullif(v_promotion->>'promotion_id','')::uuid;
      SELECT coalesce(array_agg(value::uuid),'{}'::uuid[]) INTO v_promotion_ids FROM jsonb_array_elements_text(coalesce(v_promotion->'promotion_ids','[]'::jsonb));
      v_discount := coalesce((v_promotion->>'discount_amount')::numeric,0);
      IF v_subtotal + v_delivery_fee + coalesce((v_promotion->>'gift_retail_amount')::numeric,0) > 100000 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'ยอดออเดอร์เกินวงเงินต่อรายการ';
      END IF;
      IF v_promotion_id IS NOT NULL THEN
        FOR v_gift IN SELECT value FROM jsonb_array_elements(coalesce(v_promotion->'gifts','[]'::jsonb)) LOOP
          SELECT * INTO v_product FROM public.products
          WHERE id=(v_gift.value->>'product_id')::uuid AND is_available FOR UPDATE;
          IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'P0326', MESSAGE = 'สินค้าแถมปิดขายแล้ว'; END IF;
          INSERT INTO public.order_product_items(order_id,product_id,product_name,quantity,unit_price,note)
          VALUES ((v_result->>'order_id')::uuid,v_product.id,v_product.name,
            (v_gift.value->>'quantity')::integer,0,'ของแถม: '||coalesce(v_promotion->>'name','โปรโมชั่น'));
        END LOOP;
      END IF;
      UPDATE public.orders
      SET total_amount = v_subtotal + v_delivery_fee + coalesce((v_promotion->>'gift_retail_amount')::numeric,0) - v_discount,
          subtotal_amount = v_subtotal + coalesce((v_promotion->>'gift_retail_amount')::numeric,0),
          discount_amount = v_discount,
          delivery_fee_amount = v_delivery_fee,
          promotion_id = v_promotion_id,
          promotion_ids_329 = coalesce(v_promotion_ids,'{}'::uuid[]),
          promotion_applications_329 = coalesce(v_promotion->'applied_promotions','[]'::jsonb),
          promotion_code = v_promotion->>'code',
          tracking_token_hash = v_token_hash,
          order_service = case when v_fulfillment='delivery' then 'delivery' else coalesce(p_payload->>'order_service','takeaway') end,
          customer_name = coalesce(nullif(btrim(p_payload->>'customer_name'), ''), customer_name),
          customer_phone = coalesce(nullif(btrim(p_payload->>'customer_phone'), ''), customer_phone),
          delivery_address = CASE WHEN v_fulfillment = 'delivery' THEN btrim(p_payload->>'delivery_address') ELSE NULL END,
          delivery_note = CASE WHEN v_fulfillment = 'delivery' THEN nullif(btrim(p_payload->>'delivery_note'), '') ELSE NULL END,
          delivery_latitude = CASE WHEN v_fulfillment = 'delivery' THEN v_latitude ELSE NULL END,
          delivery_longitude = CASE WHEN v_fulfillment = 'delivery' THEN v_longitude ELSE NULL END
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
$function$
;
CREATE OR REPLACE FUNCTION public.pos_create_sale(p_shift uuid, p_key uuid, p_bowls jsonb, p_products jsonb, p_received numeric, p_expected_total numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.pos_shifts%ROWTYPE; cfg public.sales_configuration%ROWTYPE; o public.orders%ROWTYPE; x jsonb; r jsonb; pr public.products%ROWTYPE; q integer; extra numeric:=0; oid uuid; h text; oldhash text; result jsonb;
BEGIN
 IF auth.uid() IS NULL OR public.has_permission('collect_pos_payments') IS NOT TRUE THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_key IS NULL OR p_bowls IS NULL OR p_products IS NULL OR jsonb_typeof(p_bowls)<>'array' OR jsonb_typeof(p_products)<>'array' OR jsonb_array_length(p_bowls)>10 OR jsonb_array_length(p_products)>100 OR jsonb_array_length(p_bowls)+jsonb_array_length(p_products)=0 OR octet_length(p_bowls::text)+octet_length(p_products::text)>131072 THEN RAISE EXCEPTION 'Invalid cart'; END IF;
 IF p_received IS NULL OR p_expected_total IS NULL OR p_received NOT BETWEEN 0 AND 10000000 OR p_expected_total NOT BETWEEN 0 AND 100000 OR p_received<>round(p_received,2) OR p_expected_total<>round(p_expected_total,2) THEN RAISE EXCEPTION 'Invalid amount'; END IF;
 h:=encode(extensions.digest(jsonb_build_array(p_shift,p_bowls,p_products,p_received,p_expected_total)::text,'sha256'),'hex');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text,0));
 SELECT * INTO o FROM public.orders WHERE idempotency_key=p_key;
 IF FOUND THEN
 SELECT payload_hash INTO oldhash FROM public.order_v5_requests WHERE request_key=p_key AND order_id=o.id;
 IF oldhash IS DISTINCT FROM h OR NOT EXISTS(SELECT 1 FROM public.pos_receipts WHERE order_id=o.id AND cashier_id=auth.uid() AND shift_id=p_shift) THEN RAISE EXCEPTION 'Request key unavailable'; END IF;
 RETURN jsonb_build_object('success',true,'duplicate',true,'order_id',o.id,'order_number',o.order_number,'total_amount',o.total_amount,'payment_status',o.payment_status);
 END IF;
 perform public.validate_checkout_contact('pos',current_setting('mala.checkout_name',true),current_setting('mala.checkout_phone',true));
 SELECT * INTO STRICT cfg FROM public.sales_configuration WHERE id=1 FOR SHARE;
 IF NOT cfg.pos_enabled OR (jsonb_array_length(p_bowls)>0 AND NOT cfg.weighted_sales) OR (jsonb_array_length(p_products)>0 AND NOT cfg.product_sales) OR (jsonb_array_length(p_bowls)=0 AND NOT cfg.product_only) OR (jsonb_array_length(p_bowls)>0 AND jsonb_array_length(p_products)>0 AND NOT cfg.mixed_sales) THEN RAISE EXCEPTION 'Sales mode disabled'; END IF;
 SELECT * INTO s FROM public.pos_shifts WHERE id=p_shift AND cashier_id=auth.uid() AND closed_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Open shift first'; END IF;
 -- Stabilize catalog prices while calculating and reserving stock.
 LOCK TABLE public.ingredients,public.products,public.sauce_settings,public.sauce_recipes,public.sauce_ingredients IN SHARE ROW EXCLUSIVE MODE;
 IF jsonb_array_length(p_bowls)>0 THEN
 r:=public.create_multi_bowl_order(jsonb_build_object('idempotency_key',p_key,'payment_method','cash','bowls',p_bowls));
 IF r->>'success' IS DISTINCT FROM 'true' OR r->>'duplicate' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Order creation failed'; END IF;
 oid:=(r->>'order_id')::uuid;
 ELSE
 INSERT INTO public.orders(order_number,idempotency_key,payment_method,payment_status,order_status,fulfillment_type,acceptance_required,total_weight,total_amount) VALUES(public.generate_multi_bowl_order_number(),p_key,'cash','pending','pending','pickup',false,0,0) RETURNING id INTO oid;
 END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_products) LOOP
 IF coalesce(x->>'quantity','') !~ '^[0-9]{1,4}$' THEN RAISE EXCEPTION 'Invalid quantity'; END IF;
 q:=(x->>'quantity')::integer;
 IF q NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid quantity'; END IF;
 SELECT * INTO pr FROM public.products WHERE id=(x->>'product_id')::uuid AND is_available IS TRUE;
 IF NOT FOUND OR pr.price IS NULL OR pr.price<0 OR pr.price<>round(pr.price,2) THEN RAISE EXCEPTION 'Product unavailable'; END IF;
 INSERT INTO public.order_product_items(order_id,product_id,product_name,quantity,unit_price) VALUES(oid,pr.id,pr.name,q,pr.price);
 extra:=extra+q*pr.price;
 END LOOP;
 UPDATE public.orders SET order_service='pos',customer_name=nullif(current_setting('mala.checkout_name',true),''),customer_phone=nullif(current_setting('mala.checkout_phone',true),''),total_amount=total_amount+extra WHERE id=oid RETURNING * INTO o;
 IF o.total_amount IS DISTINCT FROM p_expected_total OR p_received<o.total_amount THEN RAISE EXCEPTION 'Total changed or insufficient cash'; END IF;
 INSERT INTO public.order_v5_requests(request_key,order_id,payload_hash,token_hash) VALUES(p_key,oid,h,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'));
 IF NOT EXISTS(SELECT 1 FROM public.order_cost_snapshots WHERE order_id=oid) THEN RAISE EXCEPTION 'Stock/cost snapshot missing'; END IF;
 IF public.pos_collect_order(oid,p_shift,p_received) IS NOT TRUE THEN RAISE EXCEPTION 'Payment failed'; END IF;
 RETURN jsonb_build_object('success',true,'duplicate',false,'order_id',oid,'order_number',o.order_number,'total_amount',o.total_amount,'received',p_received,'change_amount',p_received-o.total_amount,'payment_status','paid');
END;
$function$
;
CREATE OR REPLACE FUNCTION public.pos_create_sale(p_shift uuid, p_key uuid, p_bowls jsonb, p_products jsonb, p_received numeric, p_expected_total numeric, p_payment_method text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.pos_shifts%ROWTYPE; cfg public.sales_configuration%ROWTYPE; o public.orders%ROWTYPE; x jsonb; r jsonb; pr public.products%ROWTYPE; q integer; extra numeric:=0; oid uuid; h text; oldhash text; result jsonb; c public.payment_configuration%ROWTYPE; tok text;
BEGIN
 IF auth.uid() IS NULL OR public.has_permission('collect_pos_payments') IS NOT TRUE THEN RAISE EXCEPTION 'Permission denied'; END IF;
 IF p_key IS NULL OR p_bowls IS NULL OR p_products IS NULL OR jsonb_typeof(p_bowls)<>'array' OR jsonb_typeof(p_products)<>'array' OR jsonb_array_length(p_bowls)>10 OR jsonb_array_length(p_products)>100 OR jsonb_array_length(p_bowls)+jsonb_array_length(p_products)=0 OR octet_length(p_bowls::text)+octet_length(p_products::text)>131072 THEN RAISE EXCEPTION 'Invalid cart'; END IF;
 IF p_payment_method IS DISTINCT FROM 'promptpay' OR p_received IS NOT NULL OR p_expected_total IS NULL OR p_expected_total NOT BETWEEN 0.01 AND 100000 OR p_expected_total<>round(p_expected_total,2) THEN RAISE EXCEPTION 'Invalid amount'; END IF;
 h:=encode(extensions.digest(jsonb_build_array(p_shift,p_bowls,p_products,p_received,p_expected_total,p_payment_method)::text,'sha256'),'hex');
 PERFORM pg_advisory_xact_lock(hashtextextended(p_key::text,0));
 SELECT * INTO o FROM public.orders WHERE idempotency_key=p_key;
 IF FOUND THEN
 SELECT payload_hash INTO oldhash FROM public.order_v5_requests WHERE request_key=p_key AND order_id=o.id;
 IF oldhash IS DISTINCT FROM h OR NOT EXISTS(SELECT 1 FROM public.pos_qr_sales WHERE order_id=o.id AND cashier_id=auth.uid() AND shift_id=p_shift) THEN RAISE EXCEPTION 'Request key unavailable'; END IF;
 RETURN jsonb_build_object('success',true,'duplicate',true,'order_id',o.id,'order_number',o.order_number,'total_amount',o.total_amount,'payment_status',o.payment_status,'promptpay_id',o.promptpay_snapshot,'slip_mode',o.slip_mode_snapshot);
 END IF;
 perform public.validate_checkout_contact('pos',current_setting('mala.checkout_name',true),current_setting('mala.checkout_phone',true));
 SELECT * INTO STRICT cfg FROM public.sales_configuration WHERE id=1 FOR SHARE;
 IF NOT cfg.pos_enabled OR (jsonb_array_length(p_bowls)>0 AND NOT cfg.weighted_sales) OR (jsonb_array_length(p_products)>0 AND NOT cfg.product_sales) OR (jsonb_array_length(p_bowls)=0 AND NOT cfg.product_only) OR (jsonb_array_length(p_bowls)>0 AND jsonb_array_length(p_products)>0 AND NOT cfg.mixed_sales) THEN RAISE EXCEPTION 'Sales mode disabled'; END IF;
 SELECT * INTO s FROM public.pos_shifts WHERE id=p_shift AND cashier_id=auth.uid() AND closed_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Open shift first'; END IF;
 SELECT * INTO STRICT c FROM public.payment_configuration WHERE id=1 FOR SHARE;
 IF c.qr_enabled IS NOT TRUE OR c.promptpay_target !~ '^(0[0-9]{9}|[0-9]{13})$' THEN RAISE EXCEPTION 'Configure PromptPay first'; END IF;
 -- Stabilize catalog prices while calculating and reserving stock.
 LOCK TABLE public.ingredients,public.products,public.sauce_settings,public.sauce_recipes,public.sauce_ingredients IN SHARE ROW EXCLUSIVE MODE;
 IF jsonb_array_length(p_bowls)>0 THEN
 r:=public.create_multi_bowl_order(jsonb_build_object('idempotency_key',p_key,'payment_method','promptpay','bowls',p_bowls));
 IF r->>'success' IS DISTINCT FROM 'true' OR r->>'duplicate' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'Order creation failed'; END IF;
 oid:=(r->>'order_id')::uuid;
 ELSE
 INSERT INTO public.orders(order_number,idempotency_key,payment_method,payment_status,order_status,fulfillment_type,acceptance_required,total_weight,total_amount) VALUES(public.generate_multi_bowl_order_number(),p_key,'promptpay','pending','pending','pickup',false,0,0) RETURNING id INTO oid;
 END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_products) LOOP
 IF coalesce(x->>'quantity','') !~ '^[0-9]{1,4}$' THEN RAISE EXCEPTION 'Invalid quantity'; END IF;
 q:=(x->>'quantity')::integer;
 IF q NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid quantity'; END IF;
 SELECT * INTO pr FROM public.products WHERE id=(x->>'product_id')::uuid AND is_available IS TRUE;
 IF NOT FOUND OR pr.price IS NULL OR pr.price<0 OR pr.price<>round(pr.price,2) THEN RAISE EXCEPTION 'Product unavailable'; END IF;
 INSERT INTO public.order_product_items(order_id,product_id,product_name,quantity,unit_price) VALUES(oid,pr.id,pr.name,q,pr.price);
 extra:=extra+q*pr.price;
 END LOOP;
 UPDATE public.orders SET order_service='pos',customer_name=nullif(current_setting('mala.checkout_name',true),''),customer_phone=nullif(current_setting('mala.checkout_phone',true),''),total_amount=total_amount+extra, promptpay_snapshot=c.promptpay_target WHERE id=oid RETURNING * INTO o;
 IF o.total_amount IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'Total changed'; END IF;
 INSERT INTO public.order_v5_requests(request_key,order_id,payload_hash,token_hash) VALUES(p_key,oid,h,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'));
 IF NOT EXISTS(SELECT 1 FROM public.order_cost_snapshots WHERE order_id=oid) THEN RAISE EXCEPTION 'Stock/cost snapshot missing'; END IF;
 INSERT INTO public.pos_qr_sales(order_id,shift_id,cashier_id) VALUES(oid,p_shift,auth.uid());
 RETURN jsonb_build_object('success',true,'duplicate',false,'order_id',oid,'order_number',o.order_number,'total_amount',o.total_amount,'promptpay_id',o.promptpay_snapshot,'slip_mode',o.slip_mode_snapshot,'payment_status','pending');
END;
$function$
;
