-- Exact POS sales RPC definitions from mala-tang-test before 329 promotion integration.
-- Function definitions only; no transactional or customer data.

-- Cash sale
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
 UPDATE public.orders SET total_amount=total_amount+extra WHERE id=oid RETURNING * INTO o;
 IF o.total_amount IS DISTINCT FROM p_expected_total OR p_received<o.total_amount THEN RAISE EXCEPTION 'Total changed or insufficient cash'; END IF;
 INSERT INTO public.order_v5_requests(request_key,order_id,payload_hash,token_hash) VALUES(p_key,oid,h,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'));
 IF NOT EXISTS(SELECT 1 FROM public.order_cost_snapshots WHERE order_id=oid) THEN RAISE EXCEPTION 'Stock/cost snapshot missing'; END IF;
 IF public.pos_collect_order(oid,p_shift,p_received) IS NOT TRUE THEN RAISE EXCEPTION 'Payment failed'; END IF;
 RETURN jsonb_build_object('success',true,'duplicate',false,'order_id',oid,'order_number',o.order_number,'total_amount',o.total_amount,'received',p_received,'change_amount',p_received-o.total_amount,'payment_status','paid');
END;
$function$
;

-- PromptPay sale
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
 UPDATE public.orders SET total_amount=total_amount+extra, promptpay_snapshot=c.promptpay_target WHERE id=oid RETURNING * INTO o;
 IF o.total_amount IS DISTINCT FROM p_expected_total THEN RAISE EXCEPTION 'Total changed'; END IF;
 INSERT INTO public.order_v5_requests(request_key,order_id,payload_hash,token_hash) VALUES(p_key,oid,h,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'));
 IF NOT EXISTS(SELECT 1 FROM public.order_cost_snapshots WHERE order_id=oid) THEN RAISE EXCEPTION 'Stock/cost snapshot missing'; END IF;
 INSERT INTO public.pos_qr_sales(order_id,shift_id,cashier_id) VALUES(oid,p_shift,auth.uid());
 RETURN jsonb_build_object('success',true,'duplicate',false,'order_id',oid,'order_number',o.order_number,'total_amount',o.total_amount,'promptpay_id',o.promptpay_snapshot,'slip_mode',o.slip_mode_snapshot,'payment_status','pending');
END;
$function$
;

