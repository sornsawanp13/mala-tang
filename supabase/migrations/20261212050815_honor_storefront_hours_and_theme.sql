-- Shop-local times, start inclusive and end exclusive. Empty settings retain
-- existing availability. Closing the storefront does not interrupt old orders.
create or replace function public.shop_hours_allow_checkout(hours jsonb, instant timestamptz)
returns boolean language plpgsql stable set search_path='' as $$
declare
  local_time timestamp := instant at time zone 'Asia/Bangkok';
  starts text:=nullif(hours->>'open','');
  ends text:=nullif(hours->>'close','');
  clock_text text:=to_char(local_time,'HH24:MI');
begin
  if (hours->'holidays') ? to_char(local_time,'YYYY-MM-DD') then return false; end if;
  if starts is null and ends is null then return true;end if;
  if starts is null or ends is null or starts !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
    or ends !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then return false; end if;
  if starts<ends then return clock_text>=starts and clock_text<ends;end if;
  return starts<>ends and (clock_text>=starts or clock_text<ends);
end $$;
revoke execute on function public.shop_hours_allow_checkout(jsonb,timestamptz) from public,anon,authenticated;
grant execute on function public.shop_hours_allow_checkout(jsonb,timestamptz) to service_role;

do $$
declare
  original text;
  updated text;
begin
  original:=pg_get_functiondef('public.read_customer_catalog_326()'::regprocedure);
  updated:=replace(original,$old$'weighted_sales', s.weighted_sales,$old$,$new$
    'within_hours', public.shop_hours_allow_checkout(shop.opening_hours,now()),
    'open',shop.opening_hours->>'open','close',shop.opening_hours->>'close',
    'shop_name',shop.shop_name,'logo_url',shop.logo_url,
    'theme_color',shop.store_theme->>'color','theme_title',shop.store_theme->>'title',
    'weighted_sales', s.weighted_sales,$new$);
  updated:=replace(updated,'FROM public.sales_configuration s WHERE s.id = 1',
    'FROM public.sales_configuration s JOIN public.shop_settings shop ON shop.id=s.id WHERE s.id = 1');
  if position('within_hours' in updated)=0 or position('shop ON shop.id' in updated)=0 then
    raise exception 'Unexpected catalog definition';
  end if;
  execute updated;
  original:=pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure);
  updated:=replace(original,'v_result := public.insert_customer_order_326(',$new$IF NOT EXISTS (
        SELECT FROM public.shop_settings WHERE id=1
          AND public.shop_hours_allow_checkout(opening_hours,now())
      ) THEN
        RAISE EXCEPTION USING ERRCODE='P0326', MESSAGE='อยู่นอกเวลารับออเดอร์ออนไลน์';
      END IF;
      v_result := public.insert_customer_order_326($new$);
  if updated=original then raise exception 'Unexpected checkout definition';end if;
  execute updated;
end $$;
