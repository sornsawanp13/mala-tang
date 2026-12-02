-- Rehearse payment of the existing nine unpaid Preview bills without consuming UI test cases.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table qa_existing_orders as
select o.id,o.total_amount,o.acceptance_required,o.accepted_at,c.total_cost,c.cost_complete
from public.orders o join public.order_cost_snapshots c on c.order_id=o.id
where o.order_number between 'MT-000115' and 'MT-000123' and o.promotion_code like 'QAUI01-%'
 and o.payment_method='cash' and o.payment_status='pending' and o.order_status='pending';
do $$
declare r record;
begin
 if (select count(*) from qa_existing_orders)<>9 or (select sum(total_amount) from qa_existing_orders)<>371.50 then
   raise exception 'Expected the nine original unpaid test orders'; end if;
 for r in select * from qa_existing_orders loop
   if r.acceptance_required and r.accepted_at is null and public.accept_customer_order(r.id) is distinct from true then raise exception 'Acceptance failed';end if;
   if public.confirm_cash_payment(r.id) is distinct from true then raise exception 'Payment failed';end if;
   if public.confirm_cash_payment(r.id) is true then raise exception 'Duplicate payment';end if;
 end loop;
end $$;
create temp table qa_finance as select entry from jsonb_array_elements(public.shop_finance_report_327(
 (now() at time zone 'Asia/Bangkok')::date,(now() at time zone 'Asia/Bangkok')::date)->'orders') entry
 join qa_existing_orders e on e.id=(entry->>'id')::uuid;
do $$ begin
 if (select count(*) from qa_finance)<>9 or (select sum((entry->>'revenue')::numeric) from qa_finance)<>371.50
 or exists(select 1 from qa_finance where entry->>'channel'<>'online' or entry->>'gross_profit' is not null)
 or exists(select 1 from public.pos_receipts join qa_existing_orders e on order_id=e.id)
 or exists(select 1 from public.stock_movements join qa_existing_orders e on order_id=e.id)
 or exists(select 1 from public.order_cost_snapshots c join qa_existing_orders e on e.id=c.order_id
    where (c.total_cost,c.cost_complete) is distinct from (e.total_cost,e.cost_complete))
 then raise exception 'Receipt, revenue, stock or incomplete-cost regression';end if;
end $$;
select count(*) as paid_orders,sum((entry->>'revenue')::numeric) as revenue,
 count(entry->>'gross_profit') as known_profits from qa_finance;
rollback;
