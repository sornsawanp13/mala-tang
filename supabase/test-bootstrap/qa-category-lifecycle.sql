-- Isolated test catalog with rollback. No real categories are removed.
begin;
create temp table qa_operator as select id from auth.users where email='owner@example.com';
select set_config('request.jwt.claim.sub',(select id::text from qa_operator),true);
set local role authenticated;
do $$
declare c uuid; p uuid; payload jsonb;
begin
  insert into public.product_categories(name) values ('QA category lifecycle') returning id into c;
  update public.product_categories set name='QA rename',is_active=false where id=c;
  if not exists(select 1 from public.product_categories where id=c and name='QA rename' and not is_active) then raise exception 'Hide failed';end if;
  update public.product_categories set is_active=true where id=c;
  select jsonb_agg(jsonb_build_object('id',id,'previous',sort_order) order by (id=c) desc,id)
    into payload from public.product_categories;
  perform public.reorder_catalog_categories(payload);
  if (select sort_order from public.product_categories where id=c)<>1 then raise exception 'Order failed';end if;
  begin
    perform public.reorder_catalog_categories('[]'::jsonb);
    raise exception 'Incomplete request accepted';
  exception when raise_exception then if sqlerrm not like 'หมวดหมู่%' then raise;end if;end;
  insert into public.products(name,unit_name,price,category_id,is_available) values('QA catalog lifecycle','ชิ้น',1,c,false) returning id into p;
  begin
    delete from public.product_categories where id=c;
    raise exception 'Used category removed';
  exception when foreign_key_violation then null;end;
  update public.products set category_id=null where id=p;
  delete from public.product_categories where id=c;
  if exists(select 1 from public.product_categories where id=c) then raise exception 'Unused category retained';end if;
end $$;
select 'PASS category lifecycle' as result;
rollback;
