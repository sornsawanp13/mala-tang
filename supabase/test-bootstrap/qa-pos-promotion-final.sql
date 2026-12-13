-- Isolated test shop only. POS regression after channel and category guards.
begin;
update public.shop_settings set promotions_enabled=true,price_per_100g=25 where id=1;
update public.ingredients set uses_shop_price=true where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
update public.checkout_contact_rules set phone_mode='optional',name_mode='optional' where channel='pos';
create temp table cases as select * from (values
 ('percent',10,4.5),('fixed',5,5),('minimum_amount',5,5),('schedule',5,5),('product',10,4.5),
 ('category',10,4.5),('bundle',1,5),('buy_x_get_y',1,15),('minimum_weight',5,5),('delivery',5,0)
) v(kind,val,expected);
insert into public.promotions(code,name,is_active,coupon_required,channel_scope,promotion_type,discount_type,
 discount_value,minimum_amount,target_product_ids,target_category_ids,buy_quantity,reward_quantity,
 reward_product_id,bundle_price,minimum_weight_grams,delivery_discount)
select 'FINAL-'||kind,kind,true,true,'both',kind,
 case when kind in ('percent','product','category') then 'percent' else 'fixed' end,
 val,case when kind='minimum_amount' then 40 else 0 end,array[p.id],array[p.category_id],2,1,p.id,25,
 case when kind='minimum_weight' then 200 else 0 end,case when kind='delivery' then 5 end
from cases cross join public.products p where p.name='QA TEST ONLY — น้ำเปล่า';
create temp table results(kind text primary key, accepted boolean, retried boolean);
do $$
declare actor uuid; sid uuid; item uuid; cart jsonb; bowl jsonb; entry record; key_id uuid;
 res jsonb; oid uuid; qty numeric; due numeric; sub numeric; b jsonb; code_arg text; sold int;
begin
 select id into strict actor from auth.users where email='pos@example.com';
 perform set_config('request.jwt.claim.sub',actor::text,true);
 insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(actor,'QA',0) returning id into sid;
 select id into strict item from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
 cart:=jsonb_build_array(jsonb_build_object('product_id',item,'quantity',3));
 select jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ',
   'spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',200)),
   'sauces','[]'::jsonb)) into strict bowl from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
 for entry in select * from cases loop
   key_id:=gen_random_uuid(); code_arg:='FINAL-'||entry.kind;
   b:=case when entry.kind='minimum_weight' then bowl else '[]' end;
   sub:=case when entry.kind='minimum_weight' then 95 else 45 end;
   sold:=case when entry.kind='buy_x_get_y' then 4 else 3 end;
   due:=sub+(sold-3)*15-entry.expected;
   select stock_quantity into qty from public.products where id=item;
   begin
     res:=public.pos_checkout_contact(sid,key_id,b,cart,120,sub,'cash',code_arg,'','');
     set constraints all immediate;
     if entry.kind='delivery' then raise exception 'Delivery promotion accepted on pickup' using errcode='XX000'; end if;
     oid:=(res->>'order_id')::uuid;
     if (public.pos_checkout_contact(sid,key_id,b,cart,120,sub,'cash',code_arg,'','')->>'order_id')::uuid is distinct from oid
      or (select count(*) from public.pos_receipts where order_id=oid and amount=due and change_amount=120-due)<>1
      or (select count(*) from public.promotion_redemptions where order_id=oid)<>1
      or (select stock_quantity from public.products where id=item) is distinct from qty-sold
      or not exists(select from public.orders where id=oid and discount_amount=entry.expected and total_amount=due)
      or (entry.kind='buy_x_get_y' and not exists(select from public.order_product_items where order_id=oid and unit_price=0 and quantity=1))
     then raise exception 'Receipt, replay, stock, discount or redemption mismatch %',entry.kind using errcode='XX000'; end if;
     insert into results values(entry.kind,true,true);
   exception when raise_exception or sqlstate 'P0326' then
     if entry.kind<>'delivery' or (select stock_quantity from public.products where id=item) is distinct from qty
       then raise exception 'Unexpected failure % %',entry.kind,sqlerrm; end if;
     insert into results values(entry.kind,false,false);
   end;
 end loop;
 if (select count(*) from results)<>10 then raise exception 'Cases missing';end if;
end $$;
select count(*) as cases,count(*) filter(where retried) as replay_ok,
 count(*) filter(where not accepted and kind='delivery') as delivery_denied from results;
rollback;
