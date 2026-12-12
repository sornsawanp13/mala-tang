-- Read-only check of legacy QA orders. Never substitute today's cost.
begin;
select o.order_number, o.total_amount,s.total_cost,s.cost_complete,s.food_product_cost_complete,s.mapped_costs_complete_327,s.extra_resource_cost,s.line_unit_costs_327,(select count(*) from public.stock_movements where order_id=o.id) stock_count,(select count(*) from public.inventory_resource_movements where order_id=o.id) resource_count from public.orders o left join public.order_cost_snapshots s on o.id=s.order_id where (o.order_number between 'MT-000115' and 'MT-000123' or o.order_number='MT-000132') order by 1;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
set local role authenticated;
select item
from jsonb_array_elements(public.shop_finance_report_327('2026-12-01','2026-12-05')->'orders') item
where item->>'number' between 'MT-000115' and 'MT-000123' or item->>'number'='MT-000132'
order by item->>'number';
rollback;
