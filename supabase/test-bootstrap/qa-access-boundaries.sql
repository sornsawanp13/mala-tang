-- Test only. Confirm that the Edge, staff and browser roles remain distinct.
begin;
create temp table qa_access as
select id as actor from auth.users where email='owner@example.com';
grant select on qa_access to authenticated;
create temp table qa_sale(order_id uuid);
grant insert on qa_sale to service_role;
grant select on qa_sale to authenticated;
set local role service_role;
insert into qa_sale
select (public.create_customer_order_326(jsonb_build_object(
  'idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
  'payment_method','cash','customer_name','QA ACL','customer_phone','0800000000',
  'order_service','takeaway','bowls','[]'::jsonb,
  'products',jsonb_build_array(jsonb_build_object('product_id',id,'quantity',1))))->>'order_id')::uuid
from public.products where name='QA TEST ONLY — น้ำเปล่า';
set constraints all immediate;
set local role authenticated;
select set_config('request.jwt.claim.sub',(select actor::text from qa_access),true);
do $$
declare
  sale uuid;
begin
  select order_id into strict sale from qa_sale;
  if not public.is_admin() or public.get_my_staff_account()->>'role' is distinct from 'owner' then
    raise exception 'QA owner missing';
  end if;
  begin
    update public.orders set order_status=order_status where id=sale;
    raise exception 'Direct status write allowed';
  exception when insufficient_privilege then null;end;
  if not public.accept_customer_order(sale) or not public.confirm_cash_payment(sale)
    or not public.start_paid_order(sale) or not public.mark_order_ready(sale)
    or not public.complete_paid_order(sale) then raise exception 'Order RPC blocked'; end if;
  if not exists(select from public.orders where id=sale and payment_status='paid' and order_status='completed')
    then raise exception 'Order incomplete'; end if;
end $$;
reset role;
do $$
declare
  target regclass;
begin
  for target in select oid::regclass from pg_class where relnamespace='public'::regnamespace and relkind='r' loop
    if not (select relrowsecurity from pg_class where oid=target)
      or has_table_privilege('anon',target,'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      or has_table_privilege('authenticated',target,'TRUNCATE,REFERENCES,TRIGGER') then
      raise exception 'Unexpected table access %',target;
    end if;
  end loop;
  if exists(select from pg_proc where pronamespace='public'::regnamespace and prosecdef
            and not coalesce(array_to_string(proconfig,','),'') like '%search_path=%')
    then raise exception 'Unpinned definer';end if;
end $$;
select count(*) as signatures,count(*) filter(where prosecdef) as definers,
  count(*) filter(where prosecdef and prorettype<>'trigger'::regtype and has_function_privilege('anon',oid,'execute')) as public_definers
from pg_proc where pronamespace='public'::regnamespace;
rollback;

begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='pos@example.com'),true);
create temp table qa_data as
select gen_random_uuid() shift_id, jsonb_build_array(jsonb_build_object(
 'cooking_method','soup','soup_name','QA TEST ONLY — ซุปทดสอบ','spice_level',null,
 'items',jsonb_build_array(jsonb_build_object('ingredient_id',id,'weight_grams',200)),'sauces','[]'::jsonb)) bowls
 from public.ingredients where name='QA TEST ONLY — ผักทดสอบ';
update public.soups set spice_enabled=false where name='QA TEST ONLY — ซุปทดสอบ';
insert into public.pos_shifts(id,cashier_id,cashier_name,opening_cash)
  select shift_id,auth.uid(),'QA ACL',0 from qa_data;
grant select on qa_data to authenticated;
set local role authenticated;
do $$
declare sale jsonb;
begin
  select public.pos_checkout_contact(shift_id,gen_random_uuid(),bowls,'[]',100,50,'cash',null,'','')
    into strict sale from qa_data;
  if (sale->>'total_amount')::numeric is distinct from 50 or (sale->>'change_amount')::numeric is distinct from 50 then
    raise exception 'POS amount mismatch';
  end if;
end $$;
select 'cashier checkout via authenticated role OK' result;
rollback;
