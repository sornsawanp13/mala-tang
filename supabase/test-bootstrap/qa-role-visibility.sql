-- Run only against mala-tang-test. Read rows under the actual RLS roles.
begin;
create temp table actor as
select split_part(email,'@',1) as label,id from auth.users where email in
('owner@example.com','kitchen@example.com','delivery@example.com','pos@example.com')
union all select 'anon',null::uuid
union all select 'suspended',user_id from public.admin_users where username='qa-owner-1211-0' and not is_active;
create temp table visibility(actor text, resource text, visible boolean, primary key(actor,resource));
do $$
declare a record; t record; allowed boolean;
begin
 if (select count(*) from actor)<>6 then raise exception 'Missing QA identity'; end if;
 for a in select * from actor loop
   perform set_config('request.jwt.claim.sub',coalesce(a.id::text,''),true);
   for t in select tablename from pg_tables where schemaname='public' loop
     if a.label='anon' then set local role anon; else set local role authenticated; end if;
     begin
       execute format('select exists (select 1 from public.%I)',t.tablename) into allowed;
     exception when insufficient_privilege then
       allowed:=false;
     end;
     reset role;
     insert into visibility values(a.label,t.tablename,allowed);
   end loop;
 end loop;
end $$;
do $$
declare n integer;
begin
  select count(*) into n from pg_tables where schemaname='public';
  if (select count(*) from visibility)<>6*n then raise exception 'Matrix incomplete'; end if;
  if exists (select from visibility where visible and actor<>'owner'
    and resource not in ('checkout_contact_rules','ingredients','sales_configuration','sauce_settings',
                         'shop_settings','soups','sauce_ingredients','sauce_recipes')
    and not (resource='admin_users' and actor<>'anon')
    and not (actor in ('delivery','kitchen') and resource in ('orders','order_bowls','order_items','order_product_items','order_sauces'))
    and not (actor='delivery' and resource='delivery_proofs')
    and not (actor='pos' and resource in ('pos_receipts','pos_shifts','pos_qr_sales'))) then
    raise exception 'Unexpected row access by non-owner';
  end if;
  if exists(select from pg_tables where schemaname='public' and not rowsecurity) or
     exists(select from pg_tables where schemaname='public' and
       has_table_privilege('anon',format('public.%I',tablename),'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')) then
    raise exception 'Anonymous write privilege or missing RLS';
  end if;
  if exists(select from pg_proc where pronamespace='public'::regnamespace and prosecdef
    and not exists(select from unnest(proconfig) setting where setting like 'search_path=%')) then
    raise exception 'Unpinned security definer';
  end if;
end $$;
select (select count(*) from visibility) as reads,
       (select count(*) from pg_policies where schemaname='public') as public_policies,
       (select count(*) from pg_policies where schemaname='storage') as storage_policies,
       count(*) signatures,count(*) filter(where prosecdef) definer,
       count(*) filter(where has_function_privilege('anon',oid,'execute') and prorettype<>'trigger'::regtype) anon_callable,
       count(*) filter(where has_function_privilege('authenticated',oid,'execute') and prorettype<>'trigger'::regtype) authenticated_callable
from pg_proc where pronamespace='public'::regnamespace;
rollback;
