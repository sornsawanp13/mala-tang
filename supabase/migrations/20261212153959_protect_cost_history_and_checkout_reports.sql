-- Keep automatic costing independent of display settings. Never rewrite a past bill.
-- Only an active owner may read this projection. The trigger and stock routines
-- continue to see the original rows. Raw catalog editing needs non-cost columns.
create or replace function private.visible_inventory_328()
returns setof public.inventory_resources
language plpgsql stable security definer set search_path = '' as $$
declare
  flags jsonb := public.read_shop_features();
  r public.inventory_resources%rowtype;
begin
  if auth.uid() is null or public.is_admin() is not true
    or (flags->>'inventory_menu')::boolean is not true then
    raise exception 'Permission denied' using errcode='42501';
  end if;
  for r in select * from public.inventory_resources loop
    if (flags->>'show_costs')::boolean is not true then r.cost_per_base_unit:=null; end if;
    return next r;
  end loop;
  return;
end $$;
revoke all on function private.visible_inventory_328() from public,anon;
grant execute on function private.visible_inventory_328() to authenticated;
create or replace function public.visible_inventory_328()
returns setof public.inventory_resources language sql stable security invoker
set search_path = '' as $$select * from private.visible_inventory_328()$$;
revoke all on function public.visible_inventory_328() from public,anon;
grant execute on function public.visible_inventory_328() to authenticated;

revoke select on public.inventory_resources from authenticated;
grant select(id,name,resource_type,base_unit_id,ingredient_id,product_id,soup_id,
 sauce_ingredient_id,sauce_recipe_id,stock_quantity,low_stock_quantity,alert_enabled,
 active,created_at,display_unit_id,category_id_328,image_url_328) on public.inventory_resources to authenticated;
create policy visible_resource_menu on public.inventory_resources as restrictive for select to authenticated
 using ((select (public.read_shop_features()->>'inventory_menu')::boolean)
     or (select (public.read_shop_features()->>'recipes_menu')::boolean));
create policy visible_stock_cost on public.stock_movements as restrictive for select to authenticated
 using ((select (public.read_shop_features()->>'show_costs')::boolean)
    and (select (public.read_shop_features()->>'inventory_menu')::boolean));
create policy visible_extra_cost on public.inventory_resource_movements as restrictive for select to authenticated
 using ((select (public.read_shop_features()->>'show_costs')::boolean));

do $migration$
declare
  p regprocedure;
  src text;
  patched text;
  visible text := '(public.read_shop_features()->>''show_costs'')::boolean IS TRUE';
begin
  for p in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace
    and proname in ('change_inventory_stock','change_stock_328','produce_inventory_recipe')
  loop
    src:=pg_get_functiondef(p);
    patched:=regexp_replace(src,'RETURN (jsonb_build_object\([^;]+\));',
      'RETURN (\1) - (CASE WHEN '||visible||
      ' THEN array[]::text[] ELSE array[''average_cost'',''production_cost''] END);','i');
    if src=patched then raise exception 'Unexpected inventory routine %',p; end if;
    execute patched;
  end loop;
  src:=pg_get_functiondef('public.inventory_history_328(date,date,text,uuid)'::regprocedure);
  patched:=replace(src,'to_jsonb(m)||','(to_jsonb(m) - (CASE WHEN '||visible||
    ' THEN array[]::text[] ELSE array[''unit_cost''] END))||');
  if src=patched then raise exception 'Unexpected movement report'; end if;
  execute patched;
  -- A zero for an incomplete snapshot is only an accumulator, not a known cost.
  src:=pg_get_functiondef('public.shop_finance_report_327(date,date)'::regprocedure);
  patched:=replace(src,'''recorded_cost'',o.recorded_cost,',
    '''recorded_cost'',case when o.costs_ready or o.recorded_cost<>0 then o.recorded_cost end,');
  if src=patched then raise exception 'Unexpected finance report'; end if;
  execute patched;
  src:=pg_get_functiondef('public.shop_order_profit(date,date)'::regprocedure);
  patched:=regexp_replace(src,'o.total_amount,\s+c.total_cost,\s+CASE WHEN c.cost_complete',
    'o.total_amount, CASE WHEN c.cost_complete IS TRUE OR c.total_cost<>0 THEN c.total_cost END, CASE WHEN c.cost_complete','i');
  if src=patched then raise exception 'Unexpected legacy report'; end if;
  execute patched;
end $migration$;
