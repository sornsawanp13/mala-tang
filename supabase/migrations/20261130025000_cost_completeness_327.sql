-- Mark order costs complete only when direct item costs and applicable soup/sauce mappings exist.
-- This changes completeness metadata; it never invents stock or cost values.
CREATE OR REPLACE FUNCTION public.order_cost_mappings_complete_327(p_order_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = '' AS $function$
  SELECT NOT EXISTS (
    SELECT 1 FROM public.order_bowls b
    WHERE b.order_id=p_order_id AND (
      (b.cooking_method='dry' AND NOT EXISTS (
        SELECT 1 FROM public.inventory_usage_rules u WHERE u.active AND u.usage_type='dry_bowl'))
      OR (b.cooking_method='soup' AND NOT EXISTS (
        SELECT 1 FROM public.soups s JOIN public.inventory_usage_rules u
          ON u.soup_id=s.id AND u.active AND u.usage_type='soup_bowl'
        WHERE s.name=b.soup_name))
    )
  ) AND NOT EXISTS (
    SELECT 1 FROM public.order_sauces os
    WHERE os.order_id=p_order_id AND (
      (os.sauce_type='recipe' AND NOT EXISTS (
        SELECT 1 FROM public.sauce_recipes sr JOIN public.inventory_usage_rules u
          ON u.sauce_recipe_id=sr.id AND u.active AND u.usage_type='sauce_cup'
        WHERE sr.name=os.sauce_name))
      OR (os.sauce_type='custom' AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(coalesce(os.ingredients,'[]'::jsonb)) AS parts(value)
        WHERE NOT EXISTS (
          SELECT 1 FROM public.inventory_usage_rules u
          WHERE u.active AND u.usage_type='sauce_spoon'
            AND u.sauce_ingredient_id=CASE WHEN coalesce(parts.value->>'ingredient_id','')~'^[0-9]+$'
              THEN (parts.value->>'ingredient_id')::bigint ELSE NULL END)))
    )
  );
$function$;
REVOKE ALL ON FUNCTION public.order_cost_mappings_complete_327(uuid) FROM PUBLIC,anon,authenticated;

DO $migration$
DECLARE def text; old text; replacement text;
BEGIN
  def:=replace(pg_get_functiondef('public.reserve_extra_inventory()'::regprocedure),chr(13)||chr(10),chr(10));
  old:='cost_complete=false, mapped_costs_complete_327=tracked_costs_complete';
  replacement:='mapped_costs_complete_327=tracked_costs_complete AND public.order_cost_mappings_complete_327(NEW.order_id),'||
    'cost_complete=(food_product_cost_complete IS TRUE AND tracked_costs_complete AND public.order_cost_mappings_complete_327(NEW.order_id))';
  IF position(old IN def)=0 THEN RAISE EXCEPTION 'Could not safely update reserve_extra_inventory completeness fields'; END IF;
  def:=replace(def,old,replacement);
  EXECUTE def;
END
$migration$;
