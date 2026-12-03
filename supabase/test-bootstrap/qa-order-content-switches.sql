-- Run only in mala-tang-test. Production customer checkout with rolled-back QA fixtures.
begin;
create temp table qa_result(feature text, blocked_reason text);
do $$
declare
  bowl jsonb; product jsonb; req jsonb; base jsonb; key text; result jsonb; message text; order_key uuid;
begin
  perform set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
  perform public.save_shop_features(public.read_shop_features(),'{"choose_soup":true,"choose_spice":true,"multiple_bowls":true,"food_notes":true,"weighted_sales":true,"product_sales":true,"product_only":true,"mixed_sales":true,"cash_enabled":true,"online_enabled":true,"takeaway":true}');
  update public.checkout_contact_rules set name_mode='optional',phone_mode='optional' where channel='takeaway';
  update public.soups set spice_enabled=true,spice_levels=array['ไม่เผ็ด','เผ็ดกลาง'] where name='QA TEST ONLY — ซุปทดสอบ';
  select jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level','เผ็ดกลาง','items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',50)),'sauces','[]'::jsonb) into strict bowl from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
  select jsonb_build_object('product_id',id,'quantity',1,'note','QA แยกถุง') into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า';
  base:=public.read_shop_features();
  foreach key in array array['choose_soup','choose_spice','multiple_bowls','food_notes','weighted_sales','product_sales','product_only','mixed_sales'] loop
    req:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),'payment_method','cash','order_service','takeaway','customer_name','QA content switches','bowls',case when key in ('product_sales','product_only','food_notes') then '[]'::jsonb when key='multiple_bowls' then jsonb_build_array(bowl,bowl) else jsonb_build_array(bowl) end,'products',case when key in ('product_sales','product_only','food_notes','mixed_sales') then jsonb_build_array(product) else '[]'::jsonb end);
    result:=public.create_customer_order_326(req);order_key:=(result->>'order_id')::uuid;
    set constraints check_new_order_features immediate; set constraints check_new_order_features deferred;
    if order_key is null then raise exception 'Enabled checkout failed: %',key;end if;
    perform public.save_shop_features(base,jsonb_build_object(key,false));
    message:=null;
    begin
      perform public.create_customer_order_326(req||jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex')));
      set constraints check_new_order_features immediate; set constraints check_new_order_features deferred;
    exception when raise_exception or sqlstate 'P0326' then message:=sqlerrm;
    end;
    if message is null then raise exception 'Disabled checkout still accepted: %',key;end if;
    insert into qa_result values(key,message);
    perform public.save_shop_features(public.read_shop_features(),base);
  end loop;
end $$;
select * from qa_result order by feature;
rollback;
