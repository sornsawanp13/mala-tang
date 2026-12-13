-- Test project only. Use the existing 200 g and 100 g choices in separate
-- bowls. No identifiers, personal information, or receipt contents are logged.
begin;
create temp table original_prices as
  select id,subtotal_amount,discount_amount,total_amount,promotion_id,promotion_code
  from public.orders;
create temp table original_items as select order_id,ingredient_id,weight_grams,price from public.order_items;
create temp table original_tickets as select order_id,amount,change_amount from public.pos_receipts;
create temp table checked(phase text,channel text,oid uuid unique,base numeric,discount numeric,net numeric);
grant insert,select on checked to authenticated,service_role;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users
  where role='owner' and is_active and deleted_at is null and not must_change_password limit 1),true);
update public.ingredients set uses_shop_price=true,stock_grams=5000
  where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
set local role authenticated;
do $qa$
declare
  ingredient uuid;
  promo uuid;
  shift_id uuid;
  bowls jsonb;
  result jsonb;
  phase record;
  channel text;
  quote jsonb;
  effective numeric;
begin
  if public.is_admin() is not true then raise exception 'Test owner missing'; end if;
  select id into strict ingredient from public.ingredients where name='QA TEST ONLY — ผักทดสอบ'
    and is_available and weight_options @> array[100,200];
  select jsonb_agg(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ',
    'spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',ingredient,
    'weight_grams',g)),'sauces','[]'::jsonb) order by g desc) into bowls from unnest(array[200,100]) g;
  perform public.save_shop_features(public.read_shop_features(),
    '{"online_enabled":true,"takeaway":true,"pos_enabled":true,"multiple_bowls":true,"cash_enabled":true,
      "weighted_sales":true,"promotions_enabled":true,"promo_minimum_weight":true,"coupons_enabled":false}');
  update public.shop_settings set price_per_100g=29,opening_hours='{}' where id=1;
  insert into public.promotions(name,code,promotion_type,discount_type,discount_value,minimum_weight_grams,
    offer_price_per_100g,channel_scope,coupon_required,is_active,starts_at,ends_at)
  values('QA weight lifecycle','QA'||substr(md5(gen_random_uuid()::text),1,12),'minimum_weight','fixed',0,300,
    25,'both',false,true,now()-interval '1 day',now()+interval '1 day') returning id into strict promo;
  shift_id:=public.pos_open_shift(0);
  for phase in select * from (values
      ('offer',29,25,87,12,75),
      ('edited',30,24.50,90,16.50,73.50),
      ('expired',30,24.50,90,0,90)
    ) v(label,rate,offer,base_amount,saving,net_amount) loop
    if phase.label='edited' then
      update public.shop_settings set price_per_100g=phase.rate where id=1;
      update public.promotions set offer_price_per_100g=phase.offer,ends_at=now()+interval '2 days' where id=promo;
      if not found then raise exception 'Owner edit failed'; end if;
    elsif phase.label='expired' then
      -- now() is fixed in this transaction. Test the exact end instant.
      update public.promotions set ends_at=now() where id=promo;
    end if;
    effective:=(public.read_customer_catalog_326()->'weight_prices'->>ingredient::text)::numeric;
    if effective is distinct from phase.rate then raise exception 'Published price failed %',phase.label; end if;
    foreach channel in array array['online','pos'] loop
      quote:=public.quote_promotion_cart_329(null,channel,phase.base_amount,300,0,null,'[]');
      if (quote->>'net_amount')::numeric is distinct from phase.net_amount
        or coalesce((quote->>'discount_amount')::numeric,0)<>phase.saving then
        raise exception 'Unexpected quote for % % net %',phase.label,channel,quote->>'net_amount'; end if;
      if channel='online' then
        set local role service_role;
        result:=public.create_customer_order_326(jsonb_build_object(
          'idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
          'customer_name','QA','payment_method','cash','order_service','takeaway','bowls',bowls));
        set local role authenticated;
      else
        result:=public.pos_checkout_contact(shift_id,gen_random_uuid(),bowls,'[]',100,phase.base_amount,'cash',null,'','');
      end if;
      if result->>'order_id' is null then raise exception 'Checkout failed % %',phase.label,channel; end if;
      insert into checked values(phase.label,channel,(result->>'order_id')::uuid,phase.base_amount,phase.saving,phase.net_amount);
    end loop;
    set constraints all immediate;
    set constraints all deferred;
  end loop;
  update public.shop_settings set price_per_100g=31 where id=1;
  update public.promotions set offer_price_per_100g=22,is_active=false where id=promo;
end
$qa$;
reset role;
set constraints all immediate;
do $verify$
begin
  if (select count(*) from checked c join public.orders o on o.id=c.oid
      where (o.subtotal_amount,o.discount_amount,o.total_amount)=(c.base,c.discount,c.net)
        and (select sum(i.price) from public.order_items i where i.order_id=c.oid)=c.base
        and (select count(*) from public.order_items i where i.order_id=c.oid)=2)<>6
    then raise exception 'Historic totals, discounts or line amounts changed'; end if;
  if (select count(*) from checked c join public.pos_receipts r on r.order_id=c.oid
      where c.channel='pos' and r.amount=c.net and r.change_amount=100-c.net)<>3
    then raise exception 'Receipt changed'; end if;
  if exists(table original_prices except all select id,subtotal_amount,discount_amount,total_amount,promotion_id,promotion_code from public.orders)
    or exists(table original_items except all select order_id,ingredient_id,weight_grams,price from public.order_items)
    or exists(table original_tickets except all select order_id,amount,change_amount from public.pos_receipts)
    then raise exception 'Pre-existing prices changed'; end if;
end
$verify$;
select phase,count(*) channels,base,discount,net,(select count(*) from original_prices) original_orders,
  (select count(*) from original_tickets) original_receipts from checked group by phase,base,discount,net order by base,net;
rollback;
