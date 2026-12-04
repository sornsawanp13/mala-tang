-- mala-tang-test only. Roll back all fixtures.
begin;
update public.ingredients set uses_shop_price=true where name='QA TEST ONLY — ผักทดสอบ';
update public.shop_settings set promotions_enabled=true,price_per_100g=29 where id=1;
update public.sales_configuration set pos_enabled=true,weighted_sales=true where id=1;
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
insert into public.promotions(name,code,promotion_type,discount_type,discount_value,minimum_weight_grams,offer_price_per_100g,channel_scope,coupon_required,is_active) values('QA weight','QAWEIGHT','minimum_weight','fixed',0,1,25,'both',true,true);
create temp table qa_bowls as select jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',200)),'sauces','[]'::jsonb)) bowls from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
create temp table qa_pieces as select jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1)) as pieces from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
create temp table sales as select public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',repeat('a',64),'payment_method','cash','customer_name','QA weight','promotion_code','QAWEIGHT','bowls',bowls,'products',pieces)) result from qa_bowls cross join qa_pieces;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='pos@example.com'),true);
create temp table qa_shift as select coalesce((select id from public.pos_shifts where cashier_id=auth.uid() and closed_at is null limit 1),gen_random_uuid()) id;
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash) select id,auth.uid(),'QA POS',0 from qa_shift on conflict(id) do nothing;

insert into sales select public.pos_create_sale_329(id,gen_random_uuid(),bowls,pieces,100,73,'cash','QAWEIGHT') from qa_shift cross join qa_bowls cross join qa_pieces;
do $$ begin if (select count(*) from sales s join public.orders o on o.id=(s.result->>'order_id')::uuid where total_amount=65 and subtotal_amount=73 and total_weight=200 and discount_amount=8)<>2 then raise exception 'Weight discount failed';end if;end $$;

update public.shop_settings set price_per_100g=30 where id=1;
do $$ begin
  if (select count(*) from public.order_items i join sales s on i.order_id=(s.result->>'order_id')::uuid where i.price=58)<>2 then raise exception 'Historic prices changed';end if;
  if (select count(*) from public.pos_receipts r join sales s on r.order_id=(s.result->>'order_id')::uuid where r.amount=65 and r.change_amount=35)<>1 then raise exception 'Wrong receipt';end if;
  update public.ingredients set uses_shop_price=false,price_per_100g=36 where name='QA TEST ONLY — ผักทดสอบ';
  update public.shop_settings set price_per_100g=31 where id=1;
  if not exists(select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ' and price_per_100g=36 and not uses_shop_price) then raise exception 'Custom rate overwritten';end if;
end $$;
select 'Mixed online and POS totals, cash change, historic prices and custom rate verified' result;
rollback;
