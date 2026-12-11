CREATE OR REPLACE FUNCTION public.shop_finance_report_327(p_start date, p_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR public.is_admin() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sales_configuration WHERE id = 1 AND finance_menu) THEN
    RAISE EXCEPTION 'ร้านปิดรายงานการเงิน' USING ERRCODE = '42501';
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
$function$;
