-- Browser clients perform checkout, stock and shop operations through row-level DML/RPC.
-- Only the trusted backend can resolve a staff login or consume its throttle.
revoke execute on function public.resolve_staff_login(text), public.check_staff_login_limit(text)
from public, anon, authenticated;
grant execute on function public.resolve_staff_login(text), public.check_staff_login_limit(text) to service_role;

do $migration$
declare entry record;
begin
  for entry in
    select t.table_name, t.grantee
    from information_schema.role_table_grants t
    where t.table_schema='public' and t.grantee in ('anon','authenticated')
      and t.privilege_type='TRUNCATE'
  loop
    execute format('revoke truncate on table public.%I from %I', entry.table_name, entry.grantee);
  end loop;
end
$migration$;
