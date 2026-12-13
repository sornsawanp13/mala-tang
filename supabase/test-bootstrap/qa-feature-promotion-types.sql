-- Uses the ten QAUI01 fixtures in mala-tang-test. No permanent changes.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where id=(select user_id from public.admin_users where role='owner' and is_active and deleted_at is null and not must_change_password limit 1)),true);
update public.sales_configuration set coupons_enabled=true,online_enabled=true,delivery_enabled=true where id=1;
update public.shop_settings set promotions_enabled=true where id=1;
update public.promotions set is_active=true where code='QAUI01-'||upper(promotion_type);
create temp table feature_type_checks (kind text, channel text, primary key(kind,channel));
do $$
declare promo record; channel text; cart jsonb; base jsonb; before_quote jsonb; after_quote jsonb; closed jsonb; fee numeric;
begin
 select jsonb_build_array(jsonb_build_object('product_id',id,'quantity',3)) into strict cart from public.products where name='QA TEST ONLY — น้ำเปล่า';
 base:=public.read_shop_features();
 for promo in select * from public.promotions where code='QAUI01-'||upper(promotion_type) loop
  foreach channel in array array['online','pos'] loop
   fee:=case when channel='online' and promo.promotion_type='delivery' then 20 else 0 end;
   before_quote:=public.quote_promotion_cart_329(promo.code,channel,45,200,fee,null,cart);
   if (before_quote->>'valid')::boolean is distinct from (not (channel='pos' and promo.promotion_type='delivery')) then raise exception 'Unexpected initial quote: % % %',promo.code,channel,before_quote;end if;
   closed:=public.save_shop_features(base,jsonb_build_object('promo_'||promo.promotion_type,false));
   after_quote:=public.quote_promotion_cart_329(promo.code,channel,45,200,fee,null,cart);
   if (after_quote->>'valid')::boolean is distinct from false or after_quote->>'promotion_id' is not null then raise exception 'Promotion still applied: % %',promo.code,channel;end if;
   perform public.save_shop_features(closed,base);
   if public.quote_promotion_cart_329(promo.code,channel,45,200,fee,null,cart) is distinct from before_quote then raise exception 'Reopened rule changed';end if;
   insert into feature_type_checks values(promo.promotion_type,channel);
  end loop;
 end loop;
 if (select count(*) from feature_type_checks)<>20 then raise exception 'Missing promotion fixtures';end if;
end $$;
select count(*) as passed from feature_type_checks;
rollback;
