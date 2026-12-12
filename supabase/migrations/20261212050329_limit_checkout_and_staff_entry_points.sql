-- Restrict operations reached through the test shop's server and staff clients.
-- Preserve overloads, owners and the service_role used by Edge Functions.
do $$
declare
  proc record;
  server_only text[] := array[
    'check_order_rate_limit','insert_customer_order_326','create_order_v5',
    'create_multi_bowl_order','create_multi_bowl_order_with_upload_token',
    'create_order_with_sauces','create_order_with_upload_token','issue_order_upload_token',
    'send_customer_chat_image','finalize_payment_slip','verify_order_upload_token'];
  staff_only text[] := array[
    'complete_paid_order','confirm_cod_payment','mark_cod_order_ready','mark_order_ready',
    'reject_customer_order','staff_username_available','start_paid_order','update_bowl_note',
    'update_order_notes','get_my_staff_account'];
begin
  for proc in select oid::regprocedure as signature,proname=any(server_only) as internal
    from pg_proc where pronamespace='public'::regnamespace
      and (proname=any(server_only) or proname=any(staff_only))
  loop
    execute format('revoke execute on function %s from public, anon',proc.signature);
    if proc.internal then
      execute format('revoke execute on function %s from authenticated',proc.signature);
    end if;
    if has_function_privilege('anon',proc.signature,'execute')
      or has_function_privilege('authenticated',proc.signature,'execute')=proc.internal
      or not has_function_privilege('service_role',proc.signature,'execute') then
      raise exception 'Unexpected grants on %',proc.signature;
    end if;
  end loop;
end $$;
