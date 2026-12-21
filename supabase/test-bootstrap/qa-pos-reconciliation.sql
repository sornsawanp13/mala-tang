-- Test only: mala-tang-test; requires the isolated QA fixtures.
-- Run only against mala-tang-test using an admin SQL session and the seeded 15 THB QA product.
begin;

do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;
update public.sales_configuration set coupons_enabled=true where id=1;
update public.shop_settings set promotions_enabled=true where id=1;
create temp table qa_cases as select * from (values ('percent',10,4.5),('fixed',5,5),('minimum_amount',5,5),('schedule',5,5),('product',10,4.5),('category',10,4.5),('bundle',1,5),('buy_x_get_y',1,15)) v(kind,val,expected);
insert into public.promotions(code,name,is_active,coupon_required,channel_scope,promotion_type,discount_type,discount_value,minimum_amount,target_product_ids,target_category_ids,buy_quantity,reward_quantity,reward_product_id,bundle_price)
select 'QACHECKOUT-'||kind,kind,true,true,'both',kind,case when kind in ('percent','product','category') then 'percent' else 'fixed' end,val,case when kind='minimum_amount' then 40 else 0 end,array[p.id],array[p.category_id],2,1,p.id,25 from qa_cases cross join lateral (select id,category_id from public.products where name='QA TEST ONLY — น้ำเปล่า' and is_available and price=15 and category_id is not null limit 1) p;

update public.products set stock_quantity=100 where name='QA TEST ONLY — น้ำเปล่า';
insert into public.inventory_costs(product_id,unit_cost)
select id,3 from public.products p where name='QA TEST ONLY — น้ำเปล่า' and not exists(select 1 from public.inventory_costs c where c.product_id=p.id);
update public.inventory_costs set unit_cost=3 where product_id in(select id from public.products where name='QA TEST ONLY — น้ำเปล่า');
update public.sales_configuration set pos_enabled=true,product_sales=true,product_only=true where id=1;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='pos@example.com'),true);
create temp table qa_shift as select coalesce((select id from public.pos_shifts where cashier_id=auth.uid() and closed_at is null limit 1),gen_random_uuid()) id;
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash) select id,auth.uid(),'QA POS',0 from qa_shift on conflict(id) do nothing;
create temp table qa_sales as
select kind,expected,public.pos_create_sale_329(s.id,gen_random_uuid(),'[]',jsonb_build_array(jsonb_build_object('product_id',p.reward_product_id,'quantity',3)),50,45,'cash',p.code) result
from qa_cases join public.promotions p on p.code='QACHECKOUT-'||kind cross join qa_shift s;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table qa_report as select x from jsonb_array_elements(public.shop_finance_report_327((now() at time zone 'Asia/Bangkok')::date,(now() at time zone 'Asia/Bangkok')::date)->'orders') x;
create temp table qa_checks as select s.kind,
  o.payment_status='paid' and o.discount_amount=s.expected and o.total_amount=45-s.expected+case when kind='buy_x_get_y' then 15 else 0 end
  and r.amount=o.total_amount and r.received=50 and r.change_amount=50-r.amount
  and c.cost_complete and c.total_cost=case when kind='buy_x_get_y' then 12 else 9 end
  and (q.x->>'gross_profit')::numeric=o.total_amount-c.total_cost
  and (q.x->>'channel')='pos'
  and (select sum(quantity_change) from public.stock_movements where order_id=o.id)=-c.total_cost/3
  and (select count(*) from public.promotion_redemptions where order_id=o.id)=1 as passed
from qa_sales s join public.orders o on o.id=(s.result->>'order_id')::uuid left join public.pos_receipts r on r.order_id=o.id left join public.order_cost_snapshots c on c.order_id=o.id left join qa_report q on q.x->>'id'=o.id::text;
do $$ begin if (select count(*) from qa_checks)<>8 or exists(select 1 from qa_checks where passed is distinct from true) then raise exception 'POS reconciliation failed'; end if; end $$;
select * from qa_checks order by kind;
rollback;
