create or replace function public.reorder_catalog_categories(p_rows jsonb)
returns boolean language plpgsql security invoker set search_path = '' as $$
begin
  if not coalesce(public.is_admin(),false) then raise exception 'Permission denied'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'Invalid category order'; end if;
  lock table public.product_categories in share row exclusive mode;
  if exists (
    select 1 from public.product_categories c full join
      jsonb_to_recordset(p_rows) as r(id uuid, previous integer) using (id)
    where c.id is null or r.id is null or c.sort_order is distinct from r.previous
  ) or jsonb_array_length(p_rows) <> (select count(*) from public.product_categories) then
    raise exception 'หมวดหมู่มีการเปลี่ยนแปลง กรุณารีเฟรชก่อนจัดลำดับ';
  end if;
  update public.product_categories c set sort_order=r.position::integer
  from jsonb_array_elements(p_rows) with ordinality as r(item,position)
  where c.id=(r.item->>'id')::uuid and c.sort_order is distinct from r.position::integer;
  return true;
end;
$$;
revoke all on function public.reorder_catalog_categories(jsonb) from public, anon;
grant execute on function public.reorder_catalog_categories(jsonb) to authenticated;
