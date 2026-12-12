-- Direct management access is separate from automatic costing at checkout.
create policy finance_enabled on public.finance_other_income_327 as restrictive to authenticated
  using ((select (public.read_shop_features()->>'finance_menu')::boolean));
create policy finance_enabled on public.finance_preferences_327 as restrictive to authenticated
  using ((select (public.read_shop_features()->>'finance_menu')::boolean));
create policy cost_visibility on public.inventory_costs as restrictive to authenticated
  using ((select (public.read_shop_features()->>'show_costs')::boolean));
create policy cost_visibility on public.order_cost_snapshots as restrictive to authenticated
  using ((select (public.read_shop_features()->>'show_costs')::boolean));

create or replace function public.guard_sales_goal_change()
returns trigger language plpgsql set search_path='' as $$
begin
  if new.sales_target is distinct from old.sales_target
     and (public.read_shop_features()->>'sales_goals')::boolean is not true then
    raise exception 'ร้านปิดเป้าหมายยอดขาย' using errcode='42501';
  end if;
  return new;
end $$;
revoke execute on function public.guard_sales_goal_change() from public,anon,authenticated;
create trigger sales_goal_change before insert or update of sales_target on public.finance_preferences_327
for each row execute function public.guard_sales_goal_change();

do $patch$
declare
  fn regprocedure;
  original text;
  body text;
  flag text;
begin
  for fn in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace
    and proname in ('inventory_low_stock','shop_finance_daily','shop_finance_summary','shop_order_profit')
  loop
    flag:=case when fn='public.inventory_low_stock()'::regprocedure then 'low_stock_alert' else 'show_costs' end;
    original:=pg_get_functiondef(fn);
    body:=replace(original,'BEGIN',format($guard$BEGIN
  IF (public.read_shop_features()->>%L)::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'ร้านปิดการแสดงข้อมูลนี้' USING ERRCODE='42501', DETAIL=%L;
  END IF;$guard$,flag,flag));
    if body=original then raise exception 'Missing guard %',fn;end if;
    execute body;
  end loop;

  -- Preserve non-cost fields, row order, and empty arrays for all ten views.
  original:=pg_get_functiondef('public.shop_finance_report_327(date,date)'::regprocedure);
  body:=replace(original,'BEGIN',$start$DECLARE
  report jsonb;
  section text;
BEGIN$start$);
  body:=replace(body,'RETURN (','report := (');
  body:=replace(body,E'\nEND;',$finish$
  IF (public.read_shop_features()->>'show_costs')::boolean IS NOT TRUE THEN
    FOREACH section IN ARRAY ARRAY['daily','orders','items'] LOOP
      report:=jsonb_set(report,array[section],coalesce((
        SELECT jsonb_agg((item - array['recorded_cost','gross_profit','costs_ready',
          'incomplete','incomplete_full','loss_lines']) order by seq)
        FROM jsonb_array_elements(report->section) with ordinality x(item,seq)
      ),'[]'::jsonb));
    END LOOP;
  END IF;
  RETURN report;
END;$finish$);
  if position('RETURN report;' in body)=0 or position('report := (' in body)=0 then raise exception 'Finance body changed'; end if;
  execute body;

  original:=pg_get_functiondef('public.pos_finance_reconciliation(date,date)'::regprocedure);
  body:=replace(original,'RETURN result;',$audit$IF (public.read_shop_features()->>'show_costs')::boolean IS NOT TRUE THEN
   result:=result-array['recorded_cost','incomplete_cost','missing_snapshot'];
 END IF;
 RETURN result;$audit$);
  if original=body then raise exception 'Reconciliation body changed';end if;
  execute body;
end $patch$;
