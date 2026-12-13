begin;
do $$
declare
  t regclass;
  operation text;
begin
  foreach t in array array[
    'public.order_request_limits'::regclass,'public.order_v5_requests'::regclass,
    'public.pos_display_sessions'::regclass,'public.pos_qr_sales'::regclass,
    'public.staff_login_limits'::regclass,'public.staff_session_revocations'::regclass
  ] loop
    if not (select relrowsecurity from pg_class where oid=t) then raise exception 'RLS missing on %',t; end if;
    foreach operation in array array['SELECT','INSERT','UPDATE','DELETE'] loop
      if has_table_privilege('anon',t,operation) or has_table_privilege('authenticated',t,operation)
        then raise exception 'Unexpected browser % on %',operation,t; end if;
      if not has_table_privilege('service_role',t,operation)
        then raise exception 'Missing backend % on %',operation,t; end if;
    end loop;
    if has_any_column_privilege('anon',t,'SELECT,INSERT,UPDATE')
      or has_any_column_privilege('authenticated',t,'SELECT,INSERT,UPDATE')
      then raise exception 'Column permissions left on %',t; end if;
  end loop;
end;
$$;
select 'six backend tables protected and available to the service' as result;
rollback;
