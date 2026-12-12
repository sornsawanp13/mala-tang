-- Keep shared catalog reads available to recipes and automatic order costing.
-- Patch the installed bodies in place to preserve signatures, ACLs and dependencies.
do $migration$
declare
  entry record;
  routine regprocedure;
  original text;
  guarded text;
begin
  for entry in select * from (values
    ('inventory_menu', array['change_inventory_stock','change_stock_328',
      'create_inventory_resource','inventory_history_328','inventory_low_stock',
      'save_inventory_conversion_328','save_inventory_usage_rule',
      'set_inventory_rule_active','update_inventory_lot_328']),
    ('recipes_menu', array['link_recipe_catalog_328','produce_inventory_lot_328',
      'produce_inventory_recipe','save_inventory_recipe_302']),
    ('finance_menu', array['pos_finance_reconciliation','shop_finance_daily',
      'shop_finance_summary','shop_order_profit'])
  ) as groups(flag,names) loop
    for routine in
      select oid::regprocedure from pg_proc
      where pronamespace='public'::regnamespace and proname=any(entry.names)
        and prolang=(select oid from pg_language where lanname='plpgsql')
    loop
      original := pg_get_functiondef(routine);
      guarded := regexp_replace(original, '\mBEGIN\M', format($guard$BEGIN
  IF (public.read_shop_features()->>%L)::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'ร้านปิดเมนูนี้' USING ERRCODE='42501', DETAIL=%L;
  END IF;$guard$, entry.flag, entry.flag), 'i');
      if guarded=original then raise exception 'Cannot guard %',routine; end if;
      execute guarded;
    end loop;
  end loop;
end $migration$;

-- Restrictive policies supplement existing owner checks. Shared unit/resource
-- reads are still required by the recipe editor when inventory is hidden.
do $policies$
declare
  entry record;
  target text;
  enabled text;
begin
  for entry in select * from (values
    ('expenses_enabled',array['expense_categories','shop_expenses']),
    ('recipes_menu',array['inventory_recipes','inventory_recipe_parts']),
    ('inventory_menu',array['inventory_preferences_328','inventory_lots_328',
      'inventory_lot_allocations_328','inventory_resource_movements','inventory_usage_rules',
      'inventory_units','inventory_resources','inventory_unit_conversions'])
  ) as groups(flag,tables) loop
    enabled := format('(select (public.read_shop_features()->>%L)::boolean)',entry.flag);
    foreach target in array entry.tables loop
      if target in ('inventory_units','inventory_resources','inventory_unit_conversions') then
        execute format('create policy menu_insert on public.%I as restrictive for insert to authenticated with check (%s)',target,enabled);
        execute format('create policy menu_update on public.%I as restrictive for update to authenticated using (%s) with check (%s)',target,enabled,enabled);
        execute format('create policy menu_delete on public.%I as restrictive for delete to authenticated using (%s)',target,enabled);
      else
        execute format('create policy menu_access on public.%I as restrictive for all to authenticated using (%s) with check (%s)',target,enabled,enabled);
      end if;
    end loop;
  end loop;
end $policies$;
