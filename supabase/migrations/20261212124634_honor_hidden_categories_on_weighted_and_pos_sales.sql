-- Preserve owner catalog editing. Restrict customer and POS sale lists.
alter policy "Public read ingredients" on public.ingredients
using (is_available and (category_id is null or
  (select public.read_customer_catalog_326()->'categories') @> jsonb_build_array(jsonb_build_object('id',category_id))));

do $$
declare
  catalog text:=pg_get_functiondef('public.read_customer_catalog_326()'::regprocedure);
  guard text:=pg_get_functiondef('public.check_new_order_features()'::regprocedure);
  needle text:='from public.ingredients i where i.is_available';
  check_items text:=$new$if exists (
   select 1 from public.order_items line
   join public.ingredients i on i.id=line.ingredient_id
   join public.product_categories c on c.id=i.category_id
   where line.order_id=new.id and c.is_active is not true
 ) or exists (
   select 1 from public.order_product_items line
   join public.products p on p.id=line.product_id
   join public.product_categories c on c.id=p.category_id
   where line.order_id=new.id and c.is_active is not true
 ) then raise exception 'หมวดสินค้าปิดขาย กรุณาเลือกใหม่'; end if;
 return null;$new$;
begin
  if position(needle in catalog)=0 or position('return null;' in guard)=0 then
    raise exception 'Unexpected catalog or checkout definition';
  end if;
  execute replace(catalog,needle,needle||' and (i.category_id is null or exists (
    select 1 from public.product_categories c where c.id=i.category_id and c.is_active))');
  execute replace(guard,'return null;',check_items);
end $$;
