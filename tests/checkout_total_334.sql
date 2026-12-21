begin;
create temp table checks(label text, amount numeric);
do $qa$
declare p jsonb;r jsonb;again jsonb;k uuid;expected numeric;g int;price numeric;cnt int;
begin
 if not exists (select 1 from supabase_migrations.schema_migrations where version='20261129120509' and name='qa_seed_test_only')
    or not exists (select 1 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ')
    or not exists (select 1 from public.soups where name='QA TEST ONLY — ซุปทดสอบ')
 then raise exception 'isolated mala-tang-test only'; end if;
 update public.ingredients set stock_grams=5000,uses_shop_price=true,is_available=true where name='QA TEST ONLY — ผักทดสอบ';
 update public.soups set is_available=true,spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
 select count(*) into cnt from public.orders;
 foreach price in array array[25,29,25.5] loop
 update public.shop_settings set price_per_100g=price where id=1;
 foreach g in array array[50,100,200] loop
 expected:=round(g*price/100,2);
 k:=gen_random_uuid();
 select jsonb_build_object('customer_name','QA334-Total','customer_phone','0800000000','fulfillment_type','pickup','order_service','takeaway','payment_method','cash','idempotency_key',k,'request_token',encode(extensions.gen_random_bytes(32),'hex'),'products','[]'::jsonb,'bowls',jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',i.id,'weight_grams',g)),'sauces','[]'::jsonb))) into strict p from ingredients i where i.name='QA TEST ONLY — ผักทดสอบ';
 begin
 perform public.create_customer_order_326(p||jsonb_build_object('expected_total',expected+1));
 raise exception 'accepted stale price';
 exception when sqlstate 'P0326' then if sqlerrm not like 'ยอดชำระเปลี่ยน%' then raise;end if;end;
 if exists(select from public.order_v5_requests where request_key=k) or (select count(*) from public.orders)<>cnt then raise exception 'order leaked';end if;
 p:=p||jsonb_build_object('expected_total',expected);
 r:=public.create_customer_order_326(p);
 cnt:=cnt+1;
 if (r->>'total_amount')::numeric is distinct from expected then raise exception 'wrong total';end if;
 update public.shop_settings set price_per_100g=price+1 where id=1;
 again:=public.create_customer_order_326(p);
 if again->>'order_id' is distinct from r->>'order_id' or (again->>'total_amount')::numeric is distinct from expected then raise exception 'bad retry';end if;
 update public.shop_settings set price_per_100g=price where id=1;
 insert into checks values(price||' x '||g,expected);
 end loop;end loop;
end $qa$;select * from checks;rollback;