-- Run only in mala-tang-test; all QA fixtures and orders roll back together.
begin;

do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;
update public.sales_configuration set coupons_enabled=true where id=1;
update public.shop_settings set promotions_enabled=true,promotion_stacking_enabled=true where id=1;
insert into public.promotions(code,name,promotion_type,discount_type,discount_value,coupon_required,stackable,release_on_cancel,usage_limit,is_active,channel_scope)
values ('QA-RETURN-A','QA return','fixed','fixed',2,true,true,true,1,true,'both'),
       ('QA-KEEP-B','QA retain','fixed','fixed',3,true,true,false,1,true,'both');
do $$
declare
  item uuid;
  cart jsonb;
  payload jsonb;
  result jsonb;
  order_key uuid;
  quote jsonb;
begin
  select id into strict item from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  cart:=jsonb_build_array(jsonb_build_object('product_id',item,'quantity',1));
  payload:=jsonb_build_object('request_token',replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''),
    'idempotency_key',gen_random_uuid(),'bowls','[]'::jsonb,'products',cart,'payment_method','cash',
    'customer_name','QA CANCELLATION','customer_phone','0800000000','promotion_code','QA-RETURN-A,QA-KEEP-B');
  result:=public.create_customer_order_326(payload);
  order_key:=(result->>'order_id')::uuid;
  if order_key is null or (result->>'total_amount')::numeric is distinct from 10 then raise exception 'Incorrect stacked total'; end if;
  if (public.create_customer_order_326(payload)->>'order_id')::uuid is distinct from order_key then raise exception 'Replay changed order'; end if;
  if (select count(*) from public.promotion_redemptions where order_id=order_key) <> 2 then raise exception 'Expected two redemptions'; end if;
  -- Change both policies after checkout. The original terms must still govern this order.
  update public.promotions set release_on_cancel=not release_on_cancel where code in ('QA-RETURN-A','QA-KEEP-B');
  update public.orders set order_status='cancelled',cancelled_at=now(),cancelled_by='customer',cancellation_reason='QA' where id=order_key;
  if (select count(*) from public.promotion_redemptions where order_id=order_key) <> 1 then raise exception 'Expected one retained redemption'; end if;
  foreach result in array array[to_jsonb('QA-RETURN-A'::text),to_jsonb('QA-KEEP-B'::text)] loop
    quote:=public.quote_promotion_cart_329(result#>>'{}','online',15,0,0,'0800000000',cart);
    if (quote->>'valid')::boolean is distinct from (result#>>'{}'='QA-RETURN-A') then raise exception 'Quota incorrect after cancellation'; end if;
  end loop;
end $$;
rollback;
