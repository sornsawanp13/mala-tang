-- mala-tang-test only. Produce one lot, sell two mixed meals, deliver one,
-- reconcile the reports and close the till without external payment or writes.
begin;
update public.ingredients set stock_grams=1000, uses_shop_price=true where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='pos';
insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active)
  values('QA 334','[[1,1],[1,2],[2,1]]',20,true);
do $qa$
declare
  manager uuid; cashier uuid; kitchen uuid; driver uuid;
  veg uuid; water uuid; soup uuid; start_qty numeric;
  ingredient uuid; broth uuid; unit_id uuid; recipe uuid; ticket uuid:=gen_random_uuid();
  till uuid; sale uuid; delivery uuid; promo uuid; order_request jsonb; pieces jsonb;
  bowls jsonb; result jsonb; tracked jsonb; report jsonb;
  today date:=(now() at time zone 'Asia/Bangkok')::date;
begin
  select user_id into strict manager from public.admin_users where is_active and role='owner' and deleted_at is null limit 1;
  select user_id into strict cashier from public.admin_users where is_active and role='staff' and deleted_at is null and permissions->>'collect_pos_payments'='true' limit 1;
  select user_id into strict kitchen from public.admin_users where is_active and role='staff' and deleted_at is null and permissions->>'manage_orders'='true' limit 1;
  select user_id into strict driver from public.admin_users where is_active and role='staff' and deleted_at is null and permissions->>'deliver_orders'='true' limit 1;
  update public.admin_users set permissions=permissions||'{"confirm_delivery_cash":true}'::jsonb where user_id=driver;
  select id into strict veg from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
  select id into strict soup from public.soups where name='QA TEST ONLY — ซุปทดสอบ';
  select id,stock_quantity into strict water,start_qty from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  pieces:=jsonb_build_array(jsonb_build_object('product_id',water,'quantity',1));
  bowls:=jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ',
      'spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',veg,'weight_grams',200)),'sauces','[]'::jsonb));
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"online_enabled":true,"pos_enabled":true,
    "delivery_enabled":true,"cod_enabled":true,"charge_delivery":true,"zone_limits":true,"assign_driver":true,
    "require_delivery_proof":false,"require_order_acceptance":true,"cash_enabled":true,"mixed_sales":true,
    "weighted_sales":true,"product_sales":true,"promotions_enabled":true,"promo_minimum_weight":true,
    "recipes_menu":true,"inventory_menu":true,"finance_menu":true,"show_costs":true}');
  update public.shop_settings set price_per_100g=29,opening_hours='{}' where id=1;
  insert into public.promotions(name,code,promotion_type,discount_type,discount_value,minimum_weight_grams,
      offer_price_per_100g,channel_scope,coupon_required,is_active,starts_at,ends_at)
    values('QA service','QA'||substr(md5(gen_random_uuid()::text),1,12),'minimum_weight','fixed',0,
      200,25,'both',false,true,now()-interval '1 hour',now()+interval '1 hour') returning id into promo;
  insert into public.inventory_costs(ingredient_id,unit_cost) values(veg,0.05)
    on conflict(ingredient_id) do update set unit_cost=excluded.unit_cost;
  insert into public.inventory_costs(product_id,unit_cost) values(water,3)
    on conflict(product_id) do update set unit_cost=excluded.unit_cost;
  insert into public.inventory_units(name,dimension) values('QA batch portion','custom') returning id into unit_id;
  ingredient:=public.create_inventory_resource('QA 334 seasoning','seasoning',unit_id);
  broth:=public.create_inventory_resource('QA 334 broth','soup',unit_id);
  perform public.change_stock_328('resource',ingredient,10,'stock_in',unit_id,20,'QA','QA-in',current_date+7);
  recipe:=public.save_inventory_recipe_302(null,jsonb_build_object('name','QA 334 base','output_resource_id',broth,
    'output_quantity',1,'parts',jsonb_build_array(jsonb_build_object('resource_id',ingredient,'base_quantity',2))));
  if public.save_inventory_recipe_302(recipe,jsonb_build_object('name','QA 334 revised','output_resource_id',broth,
    'output_quantity',2,'parts',jsonb_build_array(jsonb_build_object('resource_id',ingredient,'base_quantity',5))))
      is distinct from recipe then raise exception 'Recipe edit did not preserve identity'; end if;
  perform public.produce_inventory_lot_328(recipe,1,'QA-out',current_date+2);
  if not exists(select from public.visible_inventory_328() where id=broth and stock_quantity=2 and cost_per_base_unit=5)
    or not exists(select from public.visible_inventory_328() where id=ingredient and stock_quantity=5)
    then raise exception 'Batch cost or quantity mismatch'; end if;
  perform public.save_inventory_usage_rule(broth,'soup_bowl',1,p_soup_id=>soup,p_active=>true);
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  till:=public.pos_open_shift(100);
  result:=public.pos_checkout_contact(till,ticket,bowls,pieces,100,73,'cash',null,'','');
  sale:=(result->>'order_id')::uuid;
  if (public.pos_checkout_contact(till,ticket,bowls,pieces,100,73,'cash',null,'','')->>'order_id')::uuid
      is distinct from sale then raise exception 'POS retry'; end if;
  set constraints all immediate;
  set constraints all deferred;
  reset role;
  order_request:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
    'payment_method','cod','cod_payment_type','cash','fulfillment_type','delivery','customer_name','QA',
    'customer_phone',repeat('0',10),'delivery_address','QA','delivery_latitude',1.2,'delivery_longitude',1.2,
    'bowls',bowls,'products',pieces);
  perform set_config('request.jwt.claim.sub','',true);
  set local role service_role;
  result:=public.create_customer_order_326(order_request);
  delivery:=(result->>'order_id')::uuid;
  if (public.create_customer_order_326(order_request)->>'order_id')::uuid is distinct from delivery
    then raise exception 'Delivery retry'; end if;
  set constraints all immediate;
  set constraints all deferred;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  perform public.accept_customer_order(delivery);
  perform public.assign_delivery_staff(delivery,driver);
  perform set_config('request.jwt.claim.sub',kitchen::text,true);
  if public.start_paid_order(delivery) is not true then raise exception 'Kitchen start'; end if;
  if public.mark_order_ready(delivery) is not true then raise exception 'Kitchen ready'; end if;
  perform set_config('request.jwt.claim.sub',driver::text,true);
  perform public.update_driver_status(delivery,'delivering');
  perform public.update_driver_status(delivery,'arrived');
  perform public.driver_confirm_cash_payment(delivery);
  perform public.complete_driver_order(delivery);
  perform set_config('request.jwt.claim.sub','',true);
  set local role anon;
  tracked:=public.track_customer_order_326(delivery,result->>'tracking_token');
  if tracked->>'order_status' is distinct from 'completed' or tracked->>'payment_status' is distinct from 'paid'
    or (tracked->>'total_amount')::numeric is distinct from 85 then raise exception 'COD tracking';end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',cashier::text,true);
  if public.pos_close_shift(till,165) is not true then raise exception 'Till not closed';end if;
  perform set_config('request.jwt.claim.sub',manager::text,true);
  update public.shop_settings set price_per_100g=30 where id=1;
  update public.promotions set is_active=false where id=promo;
  update public.inventory_costs set unit_cost=0.06 where ingredient_id=veg;
  report:=public.shop_finance_report_327(today,today);
  if (select count(*) from jsonb_array_elements(report->'orders') x where (x->>'id')::uuid in(sale,delivery)
      and (x->>'costs_ready')::boolean and (x->>'recorded_cost')::numeric=18
      and (x->>'revenue')::numeric=case when x->>'id'=sale::text then 65 else 85 end
      and (x->>'gross_profit')::numeric=case when x->>'id'=sale::text then 47 else 67 end)<>2
    then raise exception 'Report net or costs differ';end if;
  reset role;
  if (select count(*) from public.pos_receipts where shift_id=till)<>1
    or not exists(select from public.pos_receipts where order_id=sale and amount=65 and change_amount=35)
    or not exists(select from public.pos_shifts where id=till and counted_cash=165 and closed_at is not null)
    or (select count(*) from public.orders where id in (sale,delivery) and discount_amount=8 and payment_status='paid')<>2
    or (select count(*) from public.promotion_redemptions where order_id in (sale,delivery))<>2
    or (select count(*) from public.order_cost_snapshots where order_id in (sale,delivery) and cost_complete and total_cost=18 and extra_resource_cost=5)<>2
    or (select stock_grams from public.ingredients where id=veg) is distinct from 600
    or (select stock_quantity from public.products where id=water) is distinct from start_qty-2
    or (select stock_quantity from public.inventory_resources where id=broth) is distinct from 0
    then raise exception 'Stock, shift, cost or promotion count';end if;
end $qa$;
set constraints all immediate;
select '2 mixed orders, one till receipt, COD tracked, 150 revenue, 36 cost, 114 gross profit, 165 in till' result;
rollback;
