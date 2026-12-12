begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
insert into public.promotions(code,name,promotion_type,discount_type,discount_value,coupon_required,is_active,channel_scope)
values ('QA-STALE-SW','QA switch stale','fixed','fixed',2,true,true,'both');
do $$
declare
  payload jsonb;
  item uuid;
  initial numeric;
  cart jsonb;
  quote jsonb;
  sale jsonb;
  flag text;
begin
  select id,stock_quantity into strict item,initial from public.products where name='QA TEST ONLY — น้ำเปล่า';
  cart:=jsonb_build_array(jsonb_build_object('product_id',item,'quantity',1));
  payload:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
    'payment_method','cash','order_service','takeaway','customer_name','QA stale','customer_phone','0800000000',
    'promotion_code','QA-STALE-SW','bowls','[]'::jsonb,'products',cart);
  perform public.save_shop_features(public.read_shop_features(),'{"promotions_enabled":true,"coupons_enabled":true}');
  quote:=public.quote_promotion_cart_329('QA-STALE-SW','online',15,0,0,'0800000000',cart);
  if (quote->>'net_amount')::numeric is distinct from 13 then raise exception 'Quote mismatch';end if;
  foreach flag in array array['coupons_enabled','promotions_enabled'] loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(flag,false));
    begin
      perform public.create_customer_order_326(payload);
      raise exception 'Stale cart accepted';
    exception when sqlstate 'P0326' then null;end;
    if (select stock_quantity from public.products where id=item) is distinct from initial then raise exception 'Stock drift';end if;
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(flag,true));
  end loop;
  sale:=public.create_customer_order_326(payload);
  if (sale->>'total_amount')::numeric is distinct from 13 or (select stock_quantity from public.products where id=item) is distinct from initial-1
    then raise exception 'Reopened cart mismatch';end if;
end $$;

do $$
declare
  recipe bigint;
  cups jsonb;
  before_close jsonb;
begin
  insert into public.sauce_recipes(name,price) values('QA stale sauce',5) returning id into recipe;
  cups:=jsonb_build_array(jsonb_build_object('type','recipe','recipe_id',recipe));
  perform public.save_shop_features(public.read_shop_features(),'{"is_enabled":true}');
  before_close:=public.calculate_bowl_sauce_total(cups);
  perform public.save_shop_features(public.read_shop_features(),'{"is_enabled":false}');
  begin
    perform public.calculate_bowl_sauce_total(cups);
    raise exception 'Disabled sauce accepted';
  exception when raise_exception then if sqlerrm<>'Sauce ordering unavailable or limit exceeded' then raise; end if;end;
  perform public.calculate_bowl_sauce_total('[]'::jsonb);
  perform public.save_shop_features(public.read_shop_features(),'{"is_enabled":true}');
  if public.calculate_bowl_sauce_total(cups) is distinct from before_close then raise exception 'Sauce quote changed';end if;
end $$;
select 'stale coupon rejected twice, stock unchanged, reopened 13, sauce quote restored' result;
rollback;
