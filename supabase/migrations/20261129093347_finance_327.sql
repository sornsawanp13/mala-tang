ALTER TABLE public.order_cost_snapshots
  ADD COLUMN line_unit_costs_327 jsonb,
  ADD COLUMN mapped_costs_complete_327 boolean;

ALTER TABLE public.shop_expenses
  ADD COLUMN cost_behavior_327 text CHECK (cost_behavior_327 IN ('fixed', 'variable'));

CREATE TABLE public.finance_other_income_327 (
  id uuid PRIMARY KEY,
  income_date date NOT NULL,
  amount numeric(14,2) NOT NULL CHECK (amount > 0),
  note text NOT NULL CHECK (char_length(btrim(note)) BETWEEN 1 AND 300),
  created_by uuid NOT NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.finance_other_income_327 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.finance_other_income_327 FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.finance_other_income_327 TO authenticated;
CREATE POLICY finance_other_income_owner_select ON public.finance_other_income_327
  FOR SELECT TO authenticated USING ((SELECT public.is_admin()));
CREATE POLICY finance_other_income_owner_insert ON public.finance_other_income_327
  FOR INSERT TO authenticated WITH CHECK ((SELECT public.is_admin()) AND created_by = (SELECT auth.uid()));

CREATE TABLE public.finance_preferences_327 (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE DEFAULT auth.uid(),
  report_view text NOT NULL CHECK (report_view IN ('summary','chart','calendar','ledger','product','expense','target','orders','loss','dashboard')),
  report_period text NOT NULL CHECK (report_period IN ('day','week','month','year','custom')),
  sales_target numeric(14,2) CHECK (sales_target > 0)
);
ALTER TABLE public.finance_preferences_327 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.finance_preferences_327 FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.finance_preferences_327 TO authenticated;
CREATE POLICY finance_preferences_owner_self ON public.finance_preferences_327 TO authenticated
  USING ((SELECT public.is_admin()) AND user_id = (SELECT auth.uid()))
  WITH CHECK ((SELECT public.is_admin()) AND user_id = (SELECT auth.uid()));

CREATE OR REPLACE FUNCTION public.reserve_v5_stock()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r record; s integer; n text; c numeric; total numeric := 0; complete boolean := true; item_costs jsonb := '{}'::jsonb;
BEGIN
 IF EXISTS (SELECT 1 FROM public.order_cost_snapshots WHERE order_id=NEW.order_id) THEN RETURN NEW; END IF;
 IF EXISTS (SELECT 1 FROM public.order_items WHERE order_id=NEW.order_id AND ingredient_id IS NULL) THEN RAISE EXCEPTION 'Missing ingredient ID'; END IF;
 FOR r IN SELECT ingredient_id AS id, sum(weight_grams)::integer AS qty FROM public.order_items WHERE order_id=NEW.order_id GROUP BY ingredient_id ORDER BY ingredient_id LOOP
   SELECT stock_grams,name INTO s,n FROM public.ingredients WHERE id=r.id AND is_available=true FOR UPDATE;
   IF NOT FOUND OR r.qty<=0 THEN RAISE EXCEPTION 'Ingredient unavailable'; END IF;
   IF s IS NOT NULL THEN
     IF s<r.qty THEN RAISE EXCEPTION 'Insufficient ingredient stock: %',n; END IF;
     UPDATE public.ingredients SET stock_grams=s-r.qty WHERE id=r.id;
     INSERT INTO public.stock_movements(ingredient_id,item_name,order_id,movement_type,quantity_change,stock_before,stock_after) VALUES(r.id,n,NEW.order_id,'sale',-r.qty,s,s-r.qty);
   END IF;
   SELECT unit_cost INTO c FROM public.inventory_costs WHERE ingredient_id=r.id;
   item_costs := item_costs || jsonb_build_object(r.id::text,c);
   IF c IS NULL THEN complete:=false; ELSE total:=total+c*r.qty; END IF;
 END LOOP;
 FOR r IN SELECT product_id AS id,sum(quantity)::integer AS qty FROM public.order_product_items WHERE order_id=NEW.order_id GROUP BY product_id ORDER BY product_id LOOP
   SELECT stock_quantity,name INTO s,n FROM public.products WHERE id=r.id AND is_available=true FOR UPDATE;
   IF NOT FOUND OR r.qty<=0 THEN RAISE EXCEPTION 'Product unavailable'; END IF;
   IF s IS NOT NULL THEN
     IF s<r.qty THEN RAISE EXCEPTION 'Insufficient product stock: %',n; END IF;
     UPDATE public.products SET stock_quantity=s-r.qty WHERE id=r.id;
     INSERT INTO public.stock_movements(product_id,item_name,order_id,movement_type,quantity_change,stock_before,stock_after) VALUES(r.id,n,NEW.order_id,'sale',-r.qty,s,s-r.qty);
   END IF;
   SELECT unit_cost INTO c FROM public.inventory_costs WHERE product_id=r.id;
   item_costs := item_costs || jsonb_build_object(r.id::text,c);
   IF c IS NULL THEN complete:=false; ELSE total:=total+c*r.qty; END IF;
 END LOOP;
 -- Full cost is not complete until soup, sauce and packaging costs are captured.
 INSERT INTO public.order_cost_snapshots(order_id,total_cost,cost_complete,food_product_cost_complete,line_unit_costs_327) VALUES(NEW.order_id,round(total,2),false,complete,item_costs);
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.reserve_extra_inventory()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r record; s record; extra numeric:=0; tracked_costs_complete boolean:=true;
BEGIN
 -- Resolve legacy name-only selectors only when unambiguous.
 IF EXISTS(SELECT 1 FROM public.order_bowls b WHERE b.order_id=NEW.order_id AND b.cooking_method='soup' AND (SELECT count(*) FROM public.soups x WHERE x.name=b.soup_name)<>1 AND EXISTS(SELECT 1 FROM public.inventory_usage_rules WHERE active AND usage_type='soup_bowl')) THEN RAISE EXCEPTION 'Ambiguous soup selector'; END IF;
 IF EXISTS(SELECT 1 FROM public.order_sauces b WHERE b.order_id=NEW.order_id AND b.sauce_type='recipe' AND (SELECT count(*) FROM public.sauce_recipes x WHERE x.name=b.sauce_name)<>1 AND EXISTS(SELECT 1 FROM public.inventory_usage_rules WHERE active AND usage_type='sauce_cup')) THEN RAISE EXCEPTION 'Ambiguous sauce selector'; END IF;
 FOR r IN SELECT q.resource_id,round(sum(q.qty),8) qty FROM (
 SELECT u.resource_id,u.base_quantity * CASE u.usage_type
 WHEN 'order' THEN 1
 WHEN 'dry_bowl' THEN (SELECT count(*) FROM public.order_bowls b WHERE b.order_id=NEW.order_id AND b.cooking_method='dry')
 WHEN 'soup_bowl' THEN (SELECT count(*) FROM public.order_bowls b JOIN public.soups x ON x.name=b.soup_name WHERE b.order_id=NEW.order_id AND b.cooking_method='soup' AND x.id=u.soup_id)
 WHEN 'sauce_cup' THEN (SELECT count(*) FROM public.order_sauces b JOIN public.sauce_recipes x ON x.name=b.sauce_name WHERE b.order_id=NEW.order_id AND b.sauce_type='recipe' AND x.id=u.sauce_recipe_id)
 WHEN 'sauce_spoon' THEN (SELECT coalesce(sum((j->>'spoons')::numeric),0) FROM public.order_sauces b CROSS JOIN LATERAL jsonb_array_elements(b.ingredients) j WHERE b.order_id=NEW.order_id AND b.sauce_type='custom' AND (j->>'ingredient_id')::bigint=u.sauce_ingredient_id)
 WHEN 'product' THEN (SELECT coalesce(sum(quantity),0) FROM public.order_product_items WHERE order_id=NEW.order_id AND product_id=u.product_id)
 ELSE 0 END AS qty FROM public.inventory_usage_rules u WHERE u.active
 ) q GROUP BY q.resource_id HAVING sum(q.qty)>0 ORDER BY q.resource_id LOOP
 SELECT * INTO STRICT s FROM public.inventory_resources WHERE id=r.resource_id FOR UPDATE;
 IF NOT s.active OR s.ingredient_id IS NOT NULL OR s.product_id IS NOT NULL THEN RAISE EXCEPTION 'Invalid extra inventory resource'; END IF;
 IF s.stock_quantity IS NOT NULL THEN
 IF s.stock_quantity<r.qty THEN RAISE EXCEPTION 'Insufficient stock: %',s.name; END IF;
 UPDATE public.inventory_resources SET stock_quantity=stock_quantity-r.qty WHERE id=r.resource_id;
 INSERT INTO public.inventory_resource_movements(resource_id,order_id,movement_type,quantity_change,stock_before,stock_after,unit_cost) VALUES(r.resource_id,NEW.order_id,'sale',-r.qty,s.stock_quantity,s.stock_quantity-r.qty,s.cost_per_base_unit);
 END IF;
 IF s.cost_per_base_unit IS NULL THEN tracked_costs_complete:=false; END IF;
 extra:=extra+coalesce(s.cost_per_base_unit,0)*r.qty;
 END LOOP;
 UPDATE public.order_cost_snapshots SET extra_resource_cost=round(extra,2),total_cost=total_cost+round(extra,2),cost_complete=false, mapped_costs_complete_327=tracked_costs_complete WHERE order_id=NEW.order_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing original cost snapshot'; END IF;
 RETURN NEW;
END $function$;

CREATE FUNCTION public.shop_finance_report_327(p_start date, p_end date)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
  END IF;
  IF p_start IS NULL OR p_end IS NULL OR p_end < p_start OR p_end - p_start > 366 THEN
    RAISE EXCEPTION 'เลือกช่วงวันที่ไม่เกิน 367 วัน';
  END IF;

  RETURN (
    WITH paid_orders AS MATERIALIZED (
      -- The order is the revenue record. A POS receipt supplies channel and timing only.
      SELECT o.id, o.order_number, o.total_amount AS revenue,
        coalesce(o.payment_confirmed_at, r.created_at, o.created_at) AS received_at,
        o.payment_confirmed_at IS NULL AND r.created_at IS NULL AS legacy_date,
        CASE WHEN r.order_id IS NULL THEN 'online' ELSE 'pos' END AS channel,
        coalesce(r.method, CASE WHEN o.payment_method = 'cod' THEN o.cod_payment_type ELSE o.payment_method END) AS payment_method,
        r.amount IS DISTINCT FROM o.total_amount AND r.order_id IS NOT NULL AS receipt_mismatch,
        s.total_cost AS recorded_cost, s.line_unit_costs_327 AS unit_costs,
        (s.cost_complete IS TRUE OR (s.food_product_cost_complete IS TRUE AND s.mapped_costs_complete_327 IS TRUE)) AS costs_ready,
        s.cost_complete IS TRUE AS full_costs
      FROM public.orders o
      LEFT JOIN public.pos_receipts r ON r.order_id = o.id
      LEFT JOIN public.order_cost_snapshots s ON s.order_id = o.id
      WHERE o.payment_status = 'paid' AND o.order_status IS DISTINCT FROM 'cancelled' AND o.cancelled_at IS NULL
        AND coalesce(o.payment_confirmed_at, r.created_at, o.created_at) >= (p_start::timestamp AT TIME ZONE 'Asia/Bangkok')
        AND coalesce(o.payment_confirmed_at, r.created_at, o.created_at) < ((p_end + 1)::timestamp AT TIME ZONE 'Asia/Bangkok')
    ), expenses AS MATERIALIZED (
      SELECT e.id, e.expense_date AS date, e.amount, e.note, e.cost_behavior_327 AS cost_behavior,
        coalesce(c.name,'ไม่ระบุ') AS category
      FROM public.shop_expenses e LEFT JOIN public.expense_categories c ON c.id = e.category_id
      WHERE e.expense_date BETWEEN p_start AND p_end
    ), income AS MATERIALIZED (
      SELECT i.id,i.income_date AS date,i.amount,i.note FROM public.finance_other_income_327 i
      WHERE i.income_date BETWEEN p_start AND p_end
    ), sales_day AS (
      SELECT (received_at AT TIME ZONE 'Asia/Bangkok')::date AS date,
        count(*) AS orders, sum(revenue) AS sales, sum(recorded_cost) AS recorded_cost,
        count(*) FILTER (WHERE NOT costs_ready) AS incomplete,
        count(*) FILTER (WHERE NOT full_costs) AS incomplete_full,
        coalesce(sum(revenue) FILTER (WHERE channel='online'),0) AS online_sales,
        coalesce(sum(revenue) FILTER (WHERE channel='pos'),0) AS pos_sales
      FROM paid_orders GROUP BY 1
    ), expense_day AS (
      SELECT date, sum(amount) AS expenses, coalesce(sum(amount) FILTER (WHERE cost_behavior='fixed'),0) AS fixed,
        coalesce(sum(amount) FILTER (WHERE cost_behavior='variable'),0) AS variable,
        count(*) FILTER (WHERE cost_behavior IS NULL) AS unclassified
      FROM expenses GROUP BY date
    ), income_day AS (
      SELECT date, sum(amount) AS other_income FROM income GROUP BY date
    ), daily AS (
      SELECT p_start + g.day AS date, coalesce(s.orders,0) AS orders, coalesce(s.sales,0) AS sales,
        coalesce(s.recorded_cost,0) AS recorded_cost, coalesce(e.expenses,0) AS expenses,
        coalesce(i.other_income,0) AS other_income, coalesce(s.incomplete,0) AS incomplete,
        coalesce(s.incomplete_full,0) AS incomplete_full,
        coalesce(s.online_sales,0) AS online_sales, coalesce(s.pos_sales,0) AS pos_sales,
        coalesce(e.fixed,0) AS fixed, coalesce(e.variable,0) AS variable, coalesce(e.unclassified,0) AS unclassified
      FROM generate_series(0,p_end-p_start) AS g(day)
      LEFT JOIN sales_day s ON s.date = p_start + g.day
      LEFT JOIN expense_day e ON e.date = p_start + g.day
      LEFT JOIN income_day i ON i.date = p_start + g.day
    ), sale_lines AS (
      SELECT 'ingredient' AS kind, i.ingredient_id AS item_id, i.ingredient_name AS name,
        'กรัม' AS unit, i.weight_grams::numeric AS quantity, i.price AS revenue,
        (o.unit_costs ->> i.ingredient_id::text)::numeric AS unit_cost
      FROM paid_orders o JOIN public.order_items i ON i.order_id=o.id
      UNION ALL
      SELECT 'product', i.product_id, i.product_name, coalesce(nullif(p.unit_name,''),'ชิ้น'), i.quantity::numeric,
        i.quantity * i.unit_price, (o.unit_costs ->> i.product_id::text)::numeric
      FROM paid_orders o JOIN public.order_product_items i ON i.order_id=o.id
      LEFT JOIN public.products p ON p.id=i.product_id
    ), grouped_items AS (
      SELECT kind, item_id, name, unit, sum(quantity) AS quantity, sum(revenue) AS revenue,
        round(sum(quantity * unit_cost),2) AS recorded_cost, count(*) FILTER (WHERE unit_cost IS NULL) AS incomplete,
        CASE WHEN count(*) FILTER (WHERE unit_cost IS NULL)=0 THEN round(sum(revenue-quantity*unit_cost),2) END AS gross_profit,
        count(*) FILTER (WHERE revenue<quantity*unit_cost) AS loss_lines
      FROM sale_lines GROUP BY kind,item_id,name,unit
    )
    SELECT jsonb_build_object(
      'daily',coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.date) FROM daily d),'[]'::jsonb),
      'orders',coalesce((SELECT jsonb_agg(jsonb_build_object(
        'id',o.id,'number',o.order_number,'date',(o.received_at AT TIME ZONE 'Asia/Bangkok')::date,
        'revenue',o.revenue,'recorded_cost',o.recorded_cost,'legacy_date',o.legacy_date,'receipt_mismatch',o.receipt_mismatch,
        'channel',o.channel,'payment_method',o.payment_method,'costs_ready',o.costs_ready,
        'gross_profit',CASE WHEN o.costs_ready THEN o.revenue-o.recorded_cost END
      ) ORDER BY o.received_at,o.id) FROM paid_orders o),'[]'::jsonb),
      'expenses',coalesce((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.date,e.id) FROM expenses e),'[]'::jsonb),
      'income',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.date,i.id) FROM income i),'[]'::jsonb),
      'items',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.name,i.kind,i.item_id) FROM grouped_items i),'[]'::jsonb)
    )
  );
END;
$$;
REVOKE ALL ON FUNCTION public.shop_finance_report_327(date,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.shop_finance_report_327(date,date) TO authenticated;
