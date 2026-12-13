-- QA only. All catalog settings, discounts and orders are transaction-local.
begin;
update public.shop_settings set promotions_enabled=true,price_per_100g=25 where id=1;
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
update public.checkout_contact_rules set phone_mode='optional',name_mode='optional' where channel='pos';
insert into public.promotions(code,name,promotion_type,discount_type,discount_value,usage_limit,usage_limit_per_customer,
  coupon_required,is_active,channel_scope) values ('QA-FINAL-LIMIT','QA','fixed','fixed',2,2,1,true,true,'both');
do $$
declare c uuid; veg uuid; item uuid; cart jsonb; bowls jsonb; actor uuid; sid uuid;
  cat jsonb; visible boolean; phase int; old_stock numeric; payload jsonb; r jsonb; q jsonb;
  via text; quota_check text;
begin
 select id into strict actor from auth.users where email='pos@example.com';
 perform set_config('request.jwt.claim.sub',actor::text,true);
 insert into public.pos_shifts(cashier_id,cashier_name,opening_cash) values(actor,'QA',0) returning id into sid;
 insert into public.product_categories(name) values('QA FINAL menu') returning id into c;
 update public.ingredients set uses_shop_price=true,category_id=c where name='QA TEST ONLY — ผักทดสอบ' returning id into strict veg;
 update public.products set category_id=c where name='QA TEST ONLY — น้ำเปล่า' and price=15 returning id,stock_quantity into strict item,old_stock;
 cart:=jsonb_build_array(jsonb_build_object('product_id',item,'quantity',1));
 bowls:=jsonb_build_array(jsonb_build_object('cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ',
   'spice_level',null,'items',jsonb_build_array(jsonb_build_object('ingredient_id',veg,'weight_grams',200)),'sauces','[]'::jsonb));
 payload:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
  'customer_name','QA','customer_phone','0800000000','payment_method','cash','order_service','takeaway','bowls',bowls,'products','[]'::jsonb);
 for phase in 1..3 loop
   visible:=phase<>2;
   update public.product_categories set is_active=visible where id=c;
   set local role anon;
   cat:=public.read_customer_catalog_326();
   if ((cat->'weight_prices')?veg::text) is distinct from visible or
     exists(select id from public.ingredients where id=veg)<>visible or
     exists(select from jsonb_array_elements(cat->'products') x where x->>'id'=item::text)<>visible
     then raise exception 'Category mismatch %',phase; end if;
   reset role;
   if phase=2 then
     foreach via in array array['online','pos'] loop
       begin
         if via='online' then perform public.create_customer_order_326(payload);
         else perform public.pos_checkout_contact(sid,gen_random_uuid(),'[]',cart,20,15,'cash',null,'','');end if;
         set constraints all immediate;
         raise exception 'Inactive category sold %',via using errcode='XX000';
       exception when raise_exception or sqlstate 'P0326' then
         if sqlerrm not like '%หมวด%' and sqlstate<>'P0326' then raise;end if;
       end;
     end loop;
     if (select stock_quantity from public.products where id=item)<>old_stock then raise exception 'Stock drift';end if;
   end if;
 end loop;
 perform public.create_customer_order_326(payload);
 set constraints all immediate;
 r:=public.pos_checkout_contact(sid,gen_random_uuid(),'[]',cart,20,15,'cash','QA-FINAL-LIMIT','','0800000000');
 if current_setting('mala.promotion_mode',true)='true' or nullif(current_setting('mala.checkout_phone',true),'') is not null
    or nullif(current_setting('mala.promotion_code',true),'') is not null then raise exception 'POS context carried into next request'; end if;
 if (r->>'total_amount')::numeric is distinct from 13 then raise exception 'POS coupon total';end if;
 foreach via in array array['online','pos'] loop
   foreach quota_check in array array['080-000-0000','0800000001'] loop
     q:=public.quote_promotion_cart_329('QA-FINAL-LIMIT',via,15,0,0,quota_check,cart);
     if (q->>'valid')::boolean is distinct from (quota_check='0800000001') then raise exception 'Customer limit % %',via,q->>'message';end if;
   end loop;
 end loop;
 set constraints all deferred;
 perform public.create_customer_order_326(payload||jsonb_build_object('idempotency_key',gen_random_uuid(),
   'request_token',encode(extensions.gen_random_bytes(32),'hex'),'customer_phone','0800000001','promotion_code','QA-FINAL-LIMIT','products',cart,'bowls','[]'::jsonb));
 foreach via in array array['online','pos'] loop
   if (public.quote_promotion_cart_329('QA-FINAL-LIMIT',via,15,0,0,'0800000002',cart)->>'valid')::boolean is distinct from false
     then raise exception 'Total quota %',via;end if;
 end loop;
 set constraints all immediate;
 if (select stock_quantity from public.products where id=item) is distinct from old_stock-2 then raise exception 'Quota stock';end if;
end $$;
select 'category open/closed/reopen, stale checkout, shared phone and total quota' as result;
rollback;
