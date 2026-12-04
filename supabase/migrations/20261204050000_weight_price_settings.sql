-- Existing checkout RPCs already price from ingredients.price_per_100g.
alter table public.ingredients add column uses_shop_price boolean not null default false;
update public.ingredients i set uses_shop_price=true
from public.shop_settings s where s.id=1 and i.price_per_100g=s.price_per_100g;

create function public.apply_shop_weight_price() returns trigger language plpgsql
set search_path='' as $$
begin
  if tg_table_name='shop_settings' then
    update public.ingredients set price_per_100g=new.price_per_100g
      where uses_shop_price and price_per_100g is distinct from new.price_per_100g;
  elsif new.uses_shop_price then
    -- Older catalog editors write only the price. Preserve an explicit custom rate.
    if tg_op='UPDATE' and old.uses_shop_price and new.price_per_100g is distinct from old.price_per_100g
      and new.price_per_100g is distinct from (select price_per_100g from public.shop_settings where id=1) then
      new.uses_shop_price:=false;
    else
      select price_per_100g into strict new.price_per_100g from public.shop_settings where id=1;
    end if;
  end if;
  return new;
end $$;
revoke all on function public.apply_shop_weight_price() from public,anon,authenticated;
create trigger sync_weight_price after update of price_per_100g on public.shop_settings
for each row when(old.price_per_100g is distinct from new.price_per_100g) execute function public.apply_shop_weight_price();
create trigger ingredient_weight_price before insert or update of price_per_100g,uses_shop_price on public.ingredients
for each row execute function public.apply_shop_weight_price();

alter table public.promotions add column offer_price_per_100g numeric(12,2)
  check(offer_price_per_100g is null or (promotion_type='minimum_weight' and offer_price_per_100g>0));

-- Extend the existing calculation, keeping redemption, stacking, gifts and caps in the same transaction.
do $migration$
declare
  fn regprocedure := 'public.quote_promotion_single_329(text,text,numeric,integer,numeric,text,jsonb)'::regprocedure;
  definition text:=pg_get_functiondef(fn);
  old_branch text:=$old$    WHEN 'minimum_weight' THEN
      v_amount:=CASE WHEN p_weight_grams>=v_p.minimum_weight_grams
        THEN CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END ELSE 0 END;$old$;
  new_branch text:=$new$    WHEN 'minimum_weight' THEN
      if v_p.offer_price_per_100g is not null then
        select s.price_per_100g-v_p.offer_price_per_100g into v_amount from public.shop_settings s where s.id=1;
        if v_amount is null or v_amount<=0 or p_weight_grams<=0 or p_weight_grams<v_p.minimum_weight_grams then
          return jsonb_build_object('valid',false,'message','ราคาหรือน้ำหนักไม่เข้าเงื่อนไขโปรโมชั่นต่อขีด');
        end if;
        if exists(select 1 from public.ingredients where is_available and price_per_100g<v_amount) then
          return jsonb_build_object('valid',false,'message','ส่วนลดต่อขีดสูงกว่าราคาวัตถุดิบที่เปิดขาย');
        end if;
        v_amount:=v_amount*p_weight_grams/100;
      else
        v_amount:=CASE WHEN p_weight_grams>=v_p.minimum_weight_grams
          THEN CASE WHEN v_p.discount_type='percent' THEN p_subtotal*v_p.discount_value/100 ELSE v_p.discount_value END ELSE 0 END;
      end if;$new$;
begin
  if position(old_branch in definition)=0 then raise exception 'Weight pricing definition changed; inspect before applying';end if;
  execute replace(definition,old_branch,new_branch);
end $migration$;
