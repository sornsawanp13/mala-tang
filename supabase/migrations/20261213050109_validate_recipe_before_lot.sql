-- Reject a missing or obsolete recipe as a validation error. Preserve the
-- existing owner check, recipe lock, stock transaction and lot metadata.
do $migration$
declare
  f regprocedure := 'shop_internal.produce_inventory_lot_328(uuid,numeric,text,date)'::regprocedure;
  original text := pg_get_functiondef(f);
  revised text;
begin
  revised := regexp_replace(original,
    'SELECT output_resource_id INTO STRICT v_resource FROM public[.]inventory_recipes WHERE id=p_recipe;',
    $sql$SELECT output_resource_id INTO v_resource FROM public.inventory_recipes WHERE id=p_recipe;
 IF NOT FOUND THEN RAISE EXCEPTION 'ไม่พบสูตรผลิต กรุณาเลือกสูตรใหม่'; END IF;$sql$);
  if revised=original then raise exception 'Unexpected recipe lookup'; end if;
  execute revised;
end
$migration$;
