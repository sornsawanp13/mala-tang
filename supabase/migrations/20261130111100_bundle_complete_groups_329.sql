-- Price only complete bundles. Leave extra units at their regular price.
DO $migration$
DECLARE
  definition text;
  old_line constant text := 'v_amount:=greatest(0,v_target_amount-v_bundle_count*v_p.bundle_price);';
BEGIN
  definition := pg_get_functiondef('public.quote_promotion_single_329(text,text,numeric,integer,numeric,text,jsonb)'::regprocedure);
  IF strpos(definition, old_line)=0 THEN
    RAISE EXCEPTION 'Expected bundle calculation not found';
  END IF;
  EXECUTE replace(definition, old_line, $replacement$
    SELECT greatest(0, coalesce(sum(eligible.price),0)-v_bundle_count*v_p.bundle_price)
    INTO v_amount
    FROM (
      SELECT pr.price
      FROM jsonb_array_elements(coalesce(p_products,'[]'::jsonb)) x(value)
      JOIN public.products pr ON pr.id=(x.value->>'product_id')::uuid AND pr.is_available
      CROSS JOIN LATERAL generate_series(1,(x.value->>'quantity')::integer)
      WHERE (cardinality(v_p.target_product_ids)=0 OR pr.id=ANY(v_p.target_product_ids))
        AND (cardinality(v_p.target_category_ids)=0 OR pr.category_id=ANY(v_p.target_category_ids))
      ORDER BY pr.price,pr.id
      LIMIT v_bundle_count*v_p.buy_quantity
    ) eligible;
$replacement$);
END;
$migration$;
