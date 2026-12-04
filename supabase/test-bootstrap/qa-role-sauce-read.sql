-- Two temporary sauce lines on existing test orders. No changes survive rollback.
begin;
create temp table qa_sauce_orders as
 select id,fulfillment_type from public.orders where order_number in ('MT-000113','MT-000226');
create temp table qa_sauce_actors as select id,split_part(email,'@',1) as role_name from auth.users
 where email in ('owner@example.com','kitchen@example.com','delivery@example.com','pos@example.com');
grant select on qa_sauce_orders,qa_sauce_actors to authenticated;
insert into public.order_sauces(order_id,cup_number,sauce_type,sauce_name,ingredients)
 select id,coalesce((select max(cup_number) from public.order_sauces where order_id=o.id),0)+1,
 'custom','QA role visibility','[{"name":"งา","spoons":1}]' from qa_sauce_orders o;
set local role authenticated;
do $$
declare a record; allowed integer; found_count integer;
begin
 if (select count(*) from qa_sauce_orders)<>2 or (select count(*) from qa_sauce_actors)<>4 then raise exception 'Missing test fixtures';end if;
 for a in select * from qa_sauce_actors loop
   perform set_config('request.jwt.claim.sub',a.id::text,true);
   allowed:=case a.role_name when 'owner' then 2 when 'kitchen' then 2 when 'delivery' then 1 else 0 end;
   select count(*) into found_count from public.order_sauces
     where order_id in(select id from qa_sauce_orders) and sauce_name='QA role visibility';
   if found_count<>allowed then raise exception '% sees %, expected %',a.role_name,found_count,allowed;end if;
   if a.role_name='delivery' and exists(select 1 from public.order_sauces s join qa_sauce_orders o on o.id=s.order_id
       where s.sauce_name='QA role visibility' and o.fulfillment_type<>'delivery') then raise exception 'Pickup leaked';end if;
 end loop;
end $$;
reset role;
select '4 sauce role scopes verified' as result;
rollback;
