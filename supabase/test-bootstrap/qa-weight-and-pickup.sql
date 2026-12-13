-- mala-tang-test only. Roll back all fixtures.
begin;
update public.shop_settings set promotions_enabled=true,price_per_100g=25 where id=1;
update public.sales_configuration set online_enabled=true,delivery_enabled=true,coupons_enabled=true,pos_enabled=true,weighted_sales=true where id=1;
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
insert into public.promotions(name,code,promotion_type,discount_type,discount_value,minimum_weight_grams,channel_scope,coupon_required,is_active) values('QA weight','QAWEIGHT','minimum_weight','fixed',5,200,'both',true,true);
create temp table qa_bowls as select jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',200)),'sauces','[]'::jsonb)) bowls from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
create temp table sales as select public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',repeat('a',64),'payment_method','cash','customer_name','QA weight','promotion_code','QAWEIGHT','bowls',bowls,'products','[]'::jsonb)) result from qa_bowls;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='staff' and is_active and deleted_at is null and permissions->>'collect_pos_payments'='true' limit 1),true);
create temp table qa_shift as select coalesce((select id from public.pos_shifts where cashier_id=auth.uid() and closed_at is null limit 1),gen_random_uuid()) id;
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash) select id,auth.uid(),'QA POS',0 from qa_shift on conflict(id) do nothing;

insert into sales select public.pos_create_sale_329(id,gen_random_uuid(),bowls,'[]',50,50,'cash','QAWEIGHT') from qa_shift cross join qa_bowls;
do $$ begin if (select count(*) from sales s join public.orders o on o.id=(s.result->>'order_id')::uuid where total_amount=45 and total_weight=200 and discount_amount=5)<>2 then raise exception 'Weight discount failed';end if;end $$;
insert into public.promotions(name,code,promotion_type,discount_type,discount_value,delivery_free,channel_scope,coupon_required,is_active) values('QA delivery pickup','QAFREESHIP','delivery','fixed',5,true,'both',true,true);
do $$ declare bills integer:=(select count(*) from public.orders); begin
-- A delivery-only code is excluded from POS quotes. Verify the channel
-- distinction before exercising the same constraint during checkout.
if (public.quote_promotion_cart_329('QAFREESHIP','online',50,200,20,null,'[]')->>'valid')::boolean is distinct from true
 or (public.quote_promotion_cart_329('QAFREESHIP','pos',50,200,0,null,'[]')->>'valid')::boolean is distinct from false
 then raise exception 'Shipping code should work only for delivery'; end if;
begin
perform public.pos_create_sale_329(id,gen_random_uuid(),bowls,'[]',50,50,'cash','QAFREESHIP') from qa_shift cross join qa_bowls;
raise exception 'Pickup accepted shipping promotion' using errcode='XX000';
exception when raise_exception then if sqlerrm not in ('โปรโมชั่นนี้ใช้ได้เมื่อเลือกจัดส่ง','ไม่พบรหัสโปรโมชั่น') then raise; end if;
end;
if (select count(*) from public.orders)<>bills then raise exception 'Unexpected order after rejected code'; end if;
end $$;
select count(*) as weight_cases from sales;
rollback;
