-- mala-tang-test only. Owner changes and all flags roll back.
begin;
update public.sales_configuration set pos_enabled=true, customer_display=true, signage_ads=true where id=1;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
set local role authenticated;
do $$
begin
  update public.customer_signage set settings='{"seconds":6,"ads":[{"active":true,"name":"A"},{"active":false,"name":"B"}]}' where id=1;
  if not found then raise exception 'Owner cannot save signage'; end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='pos@example.com'),true);
set local role authenticated;
do $$
begin
  if exists(select from public.customer_signage) then raise exception 'Cashier sees raw settings'; end if;
  if public.read_customer_signage()#>>'{ads,0,name}' is distinct from 'A' then raise exception 'Active ad missing'; end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub','',true);
set local role anon;
do $$
begin
  if exists(select from public.customer_signage) then raise exception 'Public raw settings'; end if;
  if public.read_customer_signage() is distinct from '{"seconds":6,"ads":[{"active":true,"name":"A"}]}'::jsonb then raise exception 'Unexpected public ads'; end if;
end $$;
reset role;
update public.sales_configuration set signage_ads=false where id=1;
set local role anon;
do $$
begin
  if public.read_customer_signage() is distinct from '{"seconds":6,"ads":[]}'::jsonb then raise exception 'Ad switch failed'; end if;
end $$;
reset role;
update public.sales_configuration set customer_display=false, signage_ads=true where id=1;
do $$ begin if public.read_customer_signage() is not null then raise exception 'Display switch failed'; end if; end $$;
update public.sales_configuration set customer_display=true, pos_enabled=false where id=1;
do $$ begin if public.read_customer_signage() is not null then raise exception 'POS switch failed'; end if; end $$;
update public.sales_configuration set pos_enabled=true where id=1;
set local role anon;
do $$ begin if public.read_customer_signage()#>>'{ads,0,name}' is distinct from 'A' then raise exception 'Reopen failed'; end if; end $$;
select 'PASS signage' as result;
rollback;
