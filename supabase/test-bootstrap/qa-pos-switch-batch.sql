-- mala-tang-test only. Reuse POS staff, isolate each checkout in a subtransaction.
begin;
update public.ingredients set uses_shop_price=true where name='QA TEST ONLY — ผักทดสอบ';
update public.shop_settings set price_per_100g=25 where id=1;
update public.soups set spice_enabled=true,spice_levels=array['ไม่เผ็ด','เผ็ดกลาง'] where name='QA TEST ONLY — ซุปทดสอบ';
insert into public.promotions(code,name,promotion_type,discount_type,discount_value,coupon_required,stackable,is_active,channel_scope)
values ('QA-SW-A','QA switch A','fixed','fixed',2,true,true,true,'both'),
       ('QA-SW-B','QA switch B','fixed','fixed',3,true,true,true,'both');
create temp table checks(flag text, phase text, result text);
do $$
declare
  owner_id uuid:=(select id from auth.users where email='owner@example.com');
  cashier uuid:=(select id from auth.users where email='pos@example.com');
  shift_id uuid;
  bowl jsonb;
  product jsonb;
  bowls jsonb;
  pieces jsonb;
  subtotal numeric;
  code text;
  flag text;
  phase text;
  sale jsonb;
  expected numeric;
begin
  select id into shift_id from public.pos_shifts where cashier_id=cashier and closed_at is null;
  if shift_id is null then
    insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(cashier,'QA POS',0) returning id into shift_id;
  end if;
  select jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level','เผ็ดกลาง',
    'items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',200)),'sauces','[]'::jsonb)
    into strict bowl from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
  select jsonb_build_object('product_id',id,'quantity',1)
    into strict product from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.save_shop_features(public.read_shop_features(),'{"promotions_enabled":true,"promotion_stacking_enabled":true,"coupons_enabled":true}');
  foreach flag in array array['pos_enabled','weighted_sales','product_sales','product_only','mixed_sales',
    'choose_soup','choose_spice','multiple_bowls','food_notes','promotions_enabled','coupons_enabled','promotion_stacking_enabled'] loop
    bowls:=case when flag='food_notes' then jsonb_build_array(bowl||'{"bowl_note":"QA แยกถุง"}')
      when flag='multiple_bowls' then jsonb_build_array(bowl,bowl)
      when flag in ('weighted_sales','mixed_sales','choose_soup','choose_spice') then jsonb_build_array(bowl) else '[]'::jsonb end;
    pieces:=case when bowls='[]' or flag='mixed_sales' then jsonb_build_array(product) else '[]'::jsonb end;
    subtotal:=50*jsonb_array_length(bowls)+15*jsonb_array_length(pieces);
    code:=case when flag='promotion_stacking_enabled' then 'QA-SW-A,QA-SW-B'
      when flag in ('promotions_enabled','coupons_enabled') then 'QA-SW-A' end;
    expected:=subtotal-case when code is null then 0 when flag='promotion_stacking_enabled' then 5 else 2 end;
    foreach phase in array array['open','closed','reopened'] loop
      perform set_config('request.jwt.claim.sub',owner_id::text,true);
      perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(flag,phase<>'closed'));
      perform set_config('request.jwt.claim.sub',cashier::text,true);
      begin
        sale:=public.pos_checkout_contact(shift_id,gen_random_uuid(),bowls,pieces,150,subtotal,'cash',code,'','');
        set constraints all immediate;
        if phase='closed' then raise exception 'Accepted closed %',flag using errcode='XX000';end if;
        if not exists(select from public.pos_receipts where order_id=(sale->>'order_id')::uuid and amount=expected and change_amount=150-expected)
          then raise exception 'Receipt mismatch %',flag using errcode='XX000';end if;
        if flag='food_notes' and not exists(select from public.order_bowls where order_id=(sale->>'order_id')::uuid and bowl_note='QA แยกถุง')
          then raise exception 'Lost bowl note' using errcode='XX000';end if;
        raise sqlstate 'QA001';
      exception when sqlstate 'QA001' then insert into checks values(flag,phase,'receipt');
        when raise_exception or sqlstate 'P0326' then
          if phase<>'closed' then raise exception '% % %',flag,phase,sqlerrm;end if;
          insert into checks values(flag,phase,sqlerrm);
      end;
    end loop;
  end loop;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  sale:=public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),
    'request_token',encode(extensions.gen_random_bytes(32),'hex'),'payment_method','cash',
    'customer_name','QA note','customer_phone','0800000000','order_service','takeaway',
    'bowls',jsonb_build_array(bowl||'{"bowl_note":"QA online"}'),'products','[]'::jsonb));
  if not exists(select from public.order_bowls where order_id=(sale->>'order_id')::uuid and bowl_note='QA online')
    then raise exception 'Missing online note'; end if;
end $$;
select flag,result,(select count(*) from checks) as total from checks where phase='closed';
rollback;
