-- Only test catalog entries, rolled back. No redemption or checkout.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
update public.shop_settings set promotions_enabled=true where id=1;
update public.sales_configuration set coupons_enabled=true, delivery_enabled=true, online_enabled=true, pos_enabled=true where id=1;
update public.promotions set is_active=true, coupon_required=false where code='QAUI01-'||upper(promotion_type);
create temp table checks(kind text, state text, channel text, primary key(kind,state,channel));
do $$
declare
  p record;
  phase text;
  via text;
  actor text;
  manager text:=auth.uid()::text;
  expected boolean;
  listed boolean;
  valid boolean;
begin
  for p in select id,promotion_type,code from public.promotions where code='QAUI01-'||upper(promotion_type) loop
    foreach via in array array['online','pos'] loop
      foreach phase in array array['open','type_off','master_off','coupon_off','channel_off','expired','reopen'] loop
        perform public.save_shop_features(public.read_shop_features(),
          jsonb_build_object('promo_'||p.promotion_type,phase<>'type_off','promotions_enabled',phase<>'master_off',
          'coupons_enabled',phase<>'coupon_off','online_enabled',true,'pos_enabled',true)
          || jsonb_build_object(via||'_enabled',phase<>'channel_off'));
        update public.promotions set ends_at=case when phase='expired' then now()-interval '1 second' end
          where id=p.id;
        perform set_config('request.jwt.claim.sub','',true);
        set local role anon;
        select exists(select from public.read_active_promotions(via) item where item->>'id'=p.id::text) into listed;
        valid:=(public.quote_promotion(p.code,via,45,200,20,null)->>'valid')::boolean;
        reset role;
        perform set_config('request.jwt.claim.sub',manager,true);
        expected:=phase in ('open','reopen','coupon_off') and not(via='pos' and p.promotion_type='delivery');
        if listed is distinct from expected or valid is distinct from (expected and phase<>'coupon_off') then
          raise exception 'Unexpected result % % % listed % valid %',p.promotion_type,via,phase,listed,valid;
        end if;
        insert into checks values(p.promotion_type,phase,via);
      end loop;
    end loop;
  end loop;
  if (select count(*) from checks)<>140 then raise exception 'Missing promo fixture'; end if;
  foreach actor in array array['anon','authenticated','service_role'] loop
    if has_function_privilege(actor,'public.generate_multi_bowl_order_number()','execute')<>(actor='service_role')
      or has_sequence_privilege(actor,'public.multi_bowl_order_number_seq','usage')<>(actor='service_role')
      then raise exception 'Unexpected order number grant %',actor; end if;
  end loop;
end $$;
select count(*) cases from checks;
rollback;
