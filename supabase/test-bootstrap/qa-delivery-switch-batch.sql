-- mala-tang-test only. Verify checkout, quote and assignment in one rollback batch.
begin;

do $guard$ begin if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if; end $guard$;

-- Exercise polygon routing independently of the distance rate feature.
update public.delivery_distance_rates set enabled=false where id=1;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active)
  values ('QA switch zone','[[13.7,100.4],[13.8,100.4],[13.8,100.6],[13.7,100.6]]',20,true);
create temp table checks(test text primary key);
do $$
declare
  product uuid;
  driver uuid;
  old_bill uuid;
  new_bill uuid;
  payload jsonb;
  flag text;
  expected text;
  quote jsonb;
  stock numeric;
begin
  select id,stock_quantity into strict product,stock from public.products where name='QA TEST ONLY — น้ำเปล่า';
  select id into strict driver from auth.users where email='delivery@example.com';
  perform public.save_shop_features(public.read_shop_features(),
    '{"delivery_enabled":true,"zone_limits":true,"charge_delivery":true,"assign_driver":true,"cod_enabled":true,"cash_enabled":true,"qr_enabled":true}');
  payload:=jsonb_build_object('payment_method','cod','cod_payment_type','cash','fulfillment_type','delivery',
    'customer_name','QA batch','customer_phone','0800000000','delivery_address','QA อาคารทดสอบ',
    'delivery_latitude',13.75,'delivery_longitude',100.5,'bowls','[]'::jsonb,
    'products',jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1)));
  old_bill:=(public.create_customer_order_326(payload||jsonb_build_object('idempotency_key',gen_random_uuid(),
    'request_token',encode(extensions.gen_random_bytes(32),'hex')))->>'order_id')::uuid;
  set constraints all immediate;
  set constraints all deferred;
  for flag,expected in select * from (values
    ('delivery_enabled','ตำแหน่งนี้อยู่นอกพื้นที่จัดส่ง'),
    ('cod_enabled','ร้านปิดรับเงินปลายทาง'),
    ('cash_enabled','Cash payment disabled'),
    ('qr_enabled','QR payment disabled')
  ) as cases(key,msg) loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(flag,false));
    begin
      perform public.create_customer_order_326(payload||jsonb_build_object('idempotency_key',gen_random_uuid(),
        'request_token',encode(extensions.gen_random_bytes(32),'hex'),
        'cod_payment_type',case when flag='qr_enabled' then 'promptpay' else 'cash' end));
      set constraints all immediate;
      raise exception 'Accepted %',flag;
    exception when others then if sqlerrm<>expected and not (flag in ('cash_enabled','qr_enabled','cod_enabled') and sqlstate='P0326' and sqlerrm='สั่งซื้อไม่ได้ กรุณาตรวจสอบสินค้า สต็อก และช่องทางชำระเงิน') then raise exception '% %',flag,sqlerrm; end if; end;
    insert into checks values(flag);
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(flag,true));
  end loop;
  if (public.read_delivery_zone_quote(12,100)->>'serviceable')::boolean then raise exception 'Outside accepted';end if;
  perform public.save_shop_features(public.read_shop_features(),'{"zone_limits":false,"charge_delivery":false,"assign_driver":false}');
  quote:=public.read_delivery_zone_quote(12,100);
  if not (quote @> '{"serviceable":true,"delivery_fee":0,"zone_configured":false}') then raise exception 'Quote %',quote;end if;
  insert into checks values('zone and fee off');
  new_bill:=(public.create_customer_order_326(payload||jsonb_build_object('idempotency_key',gen_random_uuid(),
    'request_token',encode(extensions.gen_random_bytes(32),'hex'),'delivery_latitude',12,'delivery_longitude',100))->>'order_id')::uuid;
  set constraints all immediate;
  perform public.assign_delivery_staff(old_bill,driver);
  begin
    perform public.assign_delivery_staff(new_bill,driver);
    raise exception 'Unexpected assignment';
  exception when raise_exception then if sqlerrm<>'ร้านปิดการมอบหมายพนักงาน' then raise; end if; end;
  insert into checks values('assignment old vs new');
  perform public.save_shop_features(public.read_shop_features(),'{"zone_limits":true,"charge_delivery":true,"assign_driver":true}');
  perform public.assign_delivery_staff(new_bill,driver);
  if not exists(select from public.orders where id=new_bill and delivery_staff_id=driver and total_amount=15 and delivery_fee_amount=0)
    or not exists(select from public.orders where id=old_bill and delivery_staff_id=driver and total_amount=35 and delivery_fee_amount=20)
    or (select stock_quantity from public.products where id=product) is distinct from stock-2
    then raise exception 'Orders or stock changed'; end if;
  insert into checks values('assignment reopened and stock');
  if (public.read_delivery_zone_quote(13.75,100.5)->>'delivery_fee')::numeric is distinct from 20
    or (public.read_delivery_zone_quote(12,100)->>'serviceable')::boolean then raise exception 'Quote after reopening';end if;
  insert into checks values('quote reopened');
end $$;
select count(*) passed from checks;
rollback;
