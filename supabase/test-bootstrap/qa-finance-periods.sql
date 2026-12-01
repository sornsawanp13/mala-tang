-- Read-only reconciliation against the isolated QA shop over Bangkok calendar boundaries.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table qa_ranges(kind,date_from,date_to) as values
  ('day',date '2026-12-01',date '2026-12-01'),
  ('week',date '2026-11-30',date '2026-12-06'),
  ('month',date '2026-11-01',date '2026-11-30'),
  ('year',date '2026-01-01',date '2026-12-31'),
  ('custom',date '2026-11-30',date '2026-12-01');
create temp table qa_totals as
select r.*,expected.*, checks.*,jsonb_array_length(report->'orders') as order_rows,jsonb_array_length(report->'daily') as day_rows
from qa_ranges r cross join lateral (select public.shop_finance_report_327(date_from,date_to) report) f
cross join lateral (select count(*) paid_orders,coalesce(sum(o.total_amount),0) paid_sales,
  coalesce(sum(o.total_amount) filter(where receipt.order_id is not null),0) pos,
  coalesce(sum(s.total_cost),0) costs
  from public.orders o left join public.pos_receipts receipt on receipt.order_id=o.id
  left join public.order_cost_snapshots s on s.order_id=o.id
  where o.payment_status='paid' and o.cancelled_at is null and o.order_status<>'cancelled'
    and (coalesce(o.payment_confirmed_at,receipt.created_at,o.created_at) at time zone 'Asia/Bangkok')::date between date_from and date_to) expected
cross join lateral (select sum(sales) report_sales,sum(pos_sales) report_pos,sum(recorded_cost) report_cost,
  sum(expenses) report_expenses,sum(other_income) report_income
  from jsonb_to_recordset(report->'daily') d(sales numeric,pos_sales numeric,recorded_cost numeric,expenses numeric,other_income numeric)) checks;
do $$begin
  if exists(select 1 from qa_totals where paid_orders<>order_rows or day_rows<>date_to-date_from+1
    or (paid_sales,pos,costs) is distinct from (report_sales,report_pos,report_cost)
    or report_expenses is distinct from (select coalesce(sum(amount),0) from public.shop_expenses where expense_date between date_from and date_to)
    or report_income is distinct from (select coalesce(sum(amount),0) from public.finance_other_income_327 where income_date between date_from and date_to))
  then raise exception 'Finance period reconciliation failed'; end if;
end $$;
select kind,paid_orders,paid_sales,report_cost from qa_totals;
rollback;
