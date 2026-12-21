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
select 'QACHECKOUT-'||kind,kind,true,true,'both',kind,case when kind in ('percent','product','category') then 'percent' else 'fixed' end,val,case when kind='minimum_amount' then 40 else 0 end,array[p.id],array[p.category_id],2,1,p.id,25 from qa_cases cross join lateral (select id,category_id from public.products where is_available and price=15 and category_id is not null limit 1) p;
create temp table qa_results as select kind,expected,public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),'payment_method','cash','customer_name','QA Checkout','customer_phone','0800000000','promotion_code',p.code,'bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',p.reward_product_id,'quantity',3)))) result from qa_cases join public.promotions p on p.code='QACHECKOUT-'||kind;
create temp table qa_checks as select kind, o.total_amount, o.discount_amount, (o.discount_amount=expected and o.total_amount=45+case when kind='buy_x_get_y' then 15 else 0 end-expected and exists(select 1 from public.promotion_redemptions r where r.order_id=o.id) and (kind<>'buy_x_get_y' or exists(select 1 from public.order_product_items i where i.order_id=o.id and i.unit_price=0 and i.quantity=1))) passed from qa_results join public.orders o on o.id=(result->>'order_id')::uuid order by kind;
DO $qa$
BEGIN
  IF (SELECT count(*) FROM qa_checks) <> 8 OR EXISTS (SELECT 1 FROM qa_checks WHERE passed IS DISTINCT FROM true) THEN
    RAISE EXCEPTION 'Expected eight passing online checkout cases';
  END IF;
END
$qa$;
SELECT * FROM qa_checks;
rollback;
