CREATE OR REPLACE FUNCTION public.pos_list_pickup_orders()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF NOT coalesce(public.has_permission('collect_pos_payments'),false) THEN RAISE EXCEPTION 'Permission denied'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC),'[]'::jsonb) FROM (
 SELECT o.id,o.order_number,o.total_amount,o.subtotal_amount,o.discount_amount,o.payment_method,o.payment_status,o.order_status,o.accepted_at,o.acceptance_required,o.promptpay_snapshot,o.created_at,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('ingredient_name',i.ingredient_name,'weight_grams',i.weight_grams,'price',i.price,'bowl_id',i.bowl_id)),'[]'::jsonb) FROM public.order_items i WHERE i.order_id=o.id) AS order_items,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('id',b.id,'bowl_number',b.bowl_number,'cooking_method',b.cooking_method,'soup_name',b.soup_name,'spice_level',b.spice_level,'bowl_note',b.bowl_note,'total_weight',b.total_weight,'total_amount',b.total_amount)),'[]'::jsonb) FROM public.order_bowls b WHERE b.order_id=o.id) AS order_bowls,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('bowl_id',s.bowl_id,'sauce_name',s.sauce_name,'ingredients',s.ingredients,'price',s.price)),'[]'::jsonb) FROM public.order_sauces s WHERE s.order_id=o.id) AS order_sauces,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('product_name',p.product_name,'quantity',p.quantity,'unit_price',p.unit_price)),'[]'::jsonb) FROM public.order_product_items p WHERE p.order_id=o.id) AS order_product_items
 FROM public.orders o WHERE o.fulfillment_type='pickup' AND NOT EXISTS (SELECT 1 FROM public.pos_qr_sales q WHERE q.order_id=o.id) AND o.cancelled_at IS NULL AND (NOT o.acceptance_required OR o.accepted_at IS NOT NULL) AND o.order_status NOT IN ('cancelled','completed') ORDER BY o.created_at DESC LIMIT 100) q);
END; $function$;

CREATE OR REPLACE FUNCTION public.pos_pending_qr_sales(p_shift uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
IF auth.uid() IS NULL OR public.has_permission('collect_pos_payments') IS NOT TRUE OR NOT EXISTS(SELECT 1 FROM public.pos_shifts WHERE id=p_shift AND cashier_id=auth.uid() AND closed_at IS NULL) THEN RAISE EXCEPTION 'Permission denied'; END IF;
RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('order_id',o.id,'order_number',o.order_number,'total_amount',o.total_amount,'subtotal_amount',o.subtotal_amount,'discount_amount',o.discount_amount,'payment_status',o.payment_status,'promptpay_id',o.promptpay_snapshot,'slip_mode',o.slip_mode_snapshot,'created_at',o.created_at) ORDER BY o.created_at),'[]'::jsonb) FROM public.pos_qr_sales q JOIN public.orders o ON o.id=q.order_id WHERE q.shift_id=p_shift AND q.cashier_id=auth.uid() AND o.cancelled_at IS NULL AND o.order_status IS DISTINCT FROM 'cancelled' AND o.payment_status IS DISTINCT FROM 'paid');
END; $function$;
