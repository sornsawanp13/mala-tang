-- Verify all bindings without logging arguments, orders or account data.
begin;
do $checks$
declare
  role_name text;
  bound int;
begin
  if exists(select from pg_proc where pronamespace='public'::regnamespace and prosecdef
    and (has_function_privilege('anon',oid,'execute') or has_function_privilege('authenticated',oid,'execute')))
  then raise exception 'Web clients can execute an elevated Data API routine'; end if;
  foreach role_name in array array['anon','authenticated','service_role'] loop
    if has_schema_privilege(role_name,'shop_internal','usage,create') then
      raise exception 'Private implementation schema accessible by %',role_name;
    end if;
    select count(*) into bound from pg_proc w
      join pg_depend d on d.classid='pg_proc'::regclass and d.objid=w.oid and d.refclassid='pg_proc'::regclass
      join pg_proc i on d.refobjid=i.oid
      where w.pronamespace='public'::regnamespace and i.pronamespace='shop_internal'::regnamespace
        and not w.prosecdef and w.prosqlbody is not null and i.prosecdef
        and i.proname=w.proname and i.proargtypes=w.proargtypes and i.prorettype=w.prorettype
        and i.proconfig=array['search_path=""'] and w.proconfig=i.proconfig
        and has_function_privilege(role_name,i.oid,'execute')=has_function_privilege(role_name,w.oid,'execute');
    if bound<>96 then raise exception 'Missing or incorrect dependencies for % (%)',role_name,bound; end if;
  end loop;
  if (select count(*) from pg_policies where schemaname='public' and policyname='block_browser_access'
    and permissive='RESTRICTIVE' and cmd='ALL' and qual='false' and with_check='false')<>6
    then raise exception 'Missing private table policies'; end if;
end $checks$;
set local role anon;
do $checks$
begin
  if public.read_shop_features() is null then raise exception 'Customer read failed'; end if;
  begin
    perform shop_internal.read_shop_features();
    raise exception 'Private schema was accessible directly';
  exception when insufficient_privilege then null; end;
end $checks$;
reset role;
select '96 invoker bindings x 3 roles, 6 restrictive policies' as result;
rollback;
