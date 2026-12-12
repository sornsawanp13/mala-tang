-- mala-tang-test only. Compare an existing completed delivery before and after redaction.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
select set_config('qa.day',(select (payment_confirmed_at at time zone 'Asia/Bangkok')::date::text from public.orders where order_number='MT-000247'),true);
set local role authenticated;
do $$
declare
  day date:=current_setting('qa.day')::date;
  phase text;
  enabled boolean;
  report jsonb;
  entry jsonb;
  summary jsonb;
begin
  foreach phase in array array['open','closed','reopened'] loop
    enabled:=phase<>'closed';
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(
      'show_costs',enabled,'low_stock_alert',enabled,'sales_goals',enabled));
    report:=public.shop_finance_report_327(day,day);
    select value into strict entry from jsonb_array_elements(report->'orders') where value->>'number'='MT-000247';
    if (entry->>'revenue')::numeric is distinct from 35 or (entry?'gross_profit')<>enabled
      or (entry?'recorded_cost')<>enabled or ((report->'daily'->0)?'recorded_cost')<>enabled
      or ((report->'items'->0)?'gross_profit')<>enabled then raise exception 'Cost visibility %',phase;end if;
    if enabled and (entry->>'gross_profit')::numeric is distinct from 32 then raise exception 'Profit mismatch';end if;
    summary:=public.pos_finance_reconciliation(day,day);
    if (summary?'recorded_cost')<>enabled then raise exception 'POS cost visibility';end if;
    if exists(select from public.inventory_costs)<>enabled or exists(select from public.order_cost_snapshots)<>enabled then raise exception 'Cost tables';end if;
    begin
      perform public.inventory_low_stock();
      if not enabled then raise exception 'Low stock enabled';end if;
    exception when insufficient_privilege then if enabled then raise;end if;end;
    begin
      perform public.shop_order_profit_326(day,day);
      if not enabled then raise exception 'Profit enabled';end if;
    exception when insufficient_privilege then if enabled then raise;end if;end;
    begin
      insert into public.finance_preferences_327(user_id,report_view,report_period,sales_target)
      values(auth.uid(),'summary','month',case when enabled then 100 else 200 end)
      on conflict(user_id) do update set sales_target=excluded.sales_target;
      if not enabled then raise exception 'Goal accepted';end if;
    exception when insufficient_privilege then if enabled then raise;end if;end;
  end loop;
end $$;
select 'revenue, profit, cost tables, POS, legacy profit, stock alerts and goals verified' result;
rollback;
