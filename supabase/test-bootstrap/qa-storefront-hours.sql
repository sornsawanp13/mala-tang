-- mala-tang-test. All changes roll back.
begin;
do $$
declare
  hours jsonb:='{"open":"16:00","close":"22:00","holidays":["2026-12-13"]}';
  payload jsonb;
  result jsonb;
  closed_today jsonb:=jsonb_build_object('holidays',jsonb_build_array(to_char(now() at time zone 'Asia/Bangkok','YYYY-MM-DD')));
begin
  if public.shop_hours_allow_checkout(hours,'2026-12-12 15:59+07')
    or not public.shop_hours_allow_checkout(hours,'2026-12-12 16:00+07')
    or public.shop_hours_allow_checkout(hours,'2026-12-12 22:00+07')
    or public.shop_hours_allow_checkout(hours,'2026-12-13 17:00+07')
    or not public.shop_hours_allow_checkout('{"open":"20:00","close":"02:00"}','2026-12-12 01:00+07')
    then raise exception 'Shop time boundary';end if;
  update public.shop_settings set opening_hours='{}',store_theme='{"color":"#692047","title":"QA"}' where id=1;
  if not (public.read_customer_catalog_326() @> '{"within_hours":true,"theme_title":"QA","theme_color":"#692047"}')
    then raise exception 'Catalog mismatch';end if;
  select jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
   'payment_method','cash','order_service','takeaway','customer_name','QA hours','customer_phone','0800000000',
   'bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1)))
    into strict payload from public.products where name='QA TEST ONLY — น้ำเปล่า';
  result:=public.create_customer_order_326(payload);
  update public.shop_settings set opening_hours=closed_today where id=1;
  if (public.read_customer_catalog_326()->>'within_hours')::boolean then raise exception 'Holiday not shown';end if;
  if (public.create_customer_order_326(payload)->>'order_id') is distinct from result->>'order_id'
    then raise exception 'Lost retry';end if;
  payload:=payload||jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'));
  begin
    perform public.create_customer_order_326(payload);
    raise exception 'Holiday accepted';
  exception when sqlstate 'P0326' then if sqlerrm<>'อยู่นอกเวลารับออเดอร์ออนไลน์' then raise;end if;end;
  update public.shop_settings set opening_hours='{}' where id=1;
  if (public.create_customer_order_326(payload)->>'total_amount')::numeric is distinct from 15 then raise exception 'Reopen';end if;
end $$;
set local role anon;
select public.read_customer_catalog_326()->>'within_hours' as open_again;
rollback;
