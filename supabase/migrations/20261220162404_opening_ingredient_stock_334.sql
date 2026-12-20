-- Owner-only, atomic first stock-in. Reuse the existing stock ledger and cost calculations.
create or replace function public.opening_ingredient_stock_334(p_lines jsonb)
returns integer language plpgsql security invoker set search_path = '' as $body$
declare
  entry jsonb;
  item_id uuid;
  grams numeric;
  cost numeric;
  saved integer:=0;
begin
  if public.is_admin() is not true or (public.read_shop_features()->>'inventory_menu')::boolean is not true
     or (public.read_shop_features()->>'show_costs')::boolean is not true then
    raise exception 'ตรวจสอบสิทธิ์เจ้าของร้านและการเปิดสต็อกกับต้นทุน' using errcode='42501';
  end if;
  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) not between 1 and 100 then
    raise exception 'กรุณาเลือกวัตถุดิบ 1–100 รายการ';
  end if;
  for entry in select x from jsonb_array_elements(p_lines) x order by (x->>'id')::uuid loop
    item_id:=(entry->>'id')::uuid;
    grams:=(entry->>'grams')::numeric;
    cost:=(entry->>'cost')::numeric;
    if jsonb_typeof(entry->'grams') is distinct from 'number' or grams not between 1 and 1000000000 or grams<>trunc(grams)
       or jsonb_typeof(entry->'cost') is distinct from 'number' or cost not between 0 and 1000000000 or cost<>round(cost,2) then
      raise exception 'ตรวจสอบน้ำหนักและต้นทุนรวม';
    end if;
    perform 1 from public.ingredients where id=item_id and is_available and stock_grams is null
      and name=entry->>'name' for update;
    if not found then
      raise exception 'ข้อมูลวัตถุดิบเปลี่ยนหรือเติมสต็อกแล้ว กรุณารีเฟรชและตรวจสอบอีกครั้ง';
    end if;
    perform public.change_stock_328('ingredient',item_id,grams,'stock_in',null,cost,'ยอดตั้งต้น',null,null,null);
    saved:=saved+1;
  end loop;
  return saved;
end
$body$;
revoke all on function public.opening_ingredient_stock_334(jsonb) from public,anon;
grant execute on function public.opening_ingredient_stock_334(jsonb) to authenticated;