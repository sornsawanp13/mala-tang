-- Original Preview fixtures may already be settled. Never alter settled bills.
begin;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users
  where role='owner' and is_active and not must_change_password and deleted_at is null limit 1),true);
create temp table qa_existing_orders as
select o.id,o.total_amount,o.acceptance_required,o.accepted_at,o.payment_status,c.total_cost,c.cost_complete
from public.orders o join public.order_cost_snapshots c on c.order_id=o.id
where (o.created_at at time zone 'Asia/Bangkok')::date=date '2026-12-01'
 and o.promotion_code like 'QAUI01-%' and not exists (select from public.pos_receipts r where r.order_id=o.id)
 and o.payment_method='cash' and ((o.payment_status='pending' and o.order_status='pending')
   or (o.payment_status='paid' and o.order_status='completed'));
do $$
declare r record;
begin
 if (select count(*) from qa_existing_orders)<>9 or (select sum(total_amount) from qa_existing_orders)<>371.50 then
   raise exception 'Expected the nine original test orders'; end if;
 for r in select * from qa_existing_orders where payment_status='pending' loop
   if r.acceptance_required and r.accepted_at is null and public.accept_customer_order(r.id) is distinct from true then raise exception 'Acceptance failed';end if;
   if public.confirm_cash_payment(r.id) is distinct from true then raise exception 'Payment failed';end if;
   if public.confirm_cash_payment(r.id) is true then raise exception 'Duplicate payment';end if;
 end loop;
end $$;
create temp table qa_finance as
with periods as (
  select distinct
    case when payment_status='paid' then date '2026-12-01' else (now() at time zone 'Asia/Bangkok')::date end as date_from,
    case when payment_status='paid' then date '2026-12-05' else (now() at time zone 'Asia/Bangkok')::date end as date_to
  from qa_existing_orders
)
select distinct entry from periods p
cross join lateral jsonb_array_elements(public.shop_finance_report_327(p.date_from,p.date_to)->'orders') entry
join qa_existing_orders e on e.id=(entry->>'id')::uuid;
do $$ begin
 if (select count(*) from qa_finance)<>9 or (select sum((entry->>'revenue')::numeric) from qa_finance)<>371.50
 or exists(select 1 from qa_finance where entry->>'channel'<>'online' or entry->>'gross_profit' is not null or entry->>'recorded_cost' is not null or entry->'costs_ready' is distinct from 'false'::jsonb)
 or exists(select 1 from public.pos_receipts join qa_existing_orders e on order_id=e.id)
 or exists(select 1 from public.stock_movements join qa_existing_orders e on order_id=e.id)
 or exists(select 1 from public.order_cost_snapshots c join qa_existing_orders e on e.id=c.order_id
    where (c.total_cost,c.cost_complete) is distinct from (e.total_cost,e.cost_complete))
 then raise exception 'Receipt, revenue, stock or incomplete-cost regression';end if;
end $$;
select (select count(*) from qa_existing_orders where payment_status='paid') as already_paid, count(*) as paid_orders,sum((entry->>'revenue')::numeric) as revenue,
 count(entry->>'gross_profit') as known_profits from qa_finance;
rollback;
