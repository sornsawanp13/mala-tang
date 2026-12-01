-- mala-tang-test only. All changes to the test driver's account are rolled back.
begin;
do $$
declare
  driver public.admin_users%rowtype;
  account_id uuid;
begin
  select a.* into strict driver from public.admin_users a join auth.users u on u.id=a.user_id where u.email='delivery@example.com';
  foreach account_id in array array(select id from auth.users where email in ('kitchen@example.com','pos@example.com','delivery@example.com')) loop
    perform set_config('request.jwt.claim.sub',account_id::text,true);
    begin
      perform public.list_staff_accounts();
      raise exception 'Unexpected staff directory access';
    exception when raise_exception then
      if sqlerrm <> 'Permission denied' then raise; end if;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
  if jsonb_array_length(public.list_staff_accounts())<4 then raise exception 'Missing staff'; end if;
  perform public.update_staff_account(driver.user_id,driver.username,driver.display_name,
    driver.permissions||'{"confirm_delivery_cash":true}'::jsonb,false);
  if exists(select 1 from public.admin_users where user_id=driver.user_id and is_active) then raise exception 'Suspension failed'; end if;
  perform public.update_staff_account(driver.user_id,driver.username,driver.display_name,driver.permissions,true);
  perform public.remove_staff_account(driver.user_id,'QA rollback only');
  if not exists(select 1 from public.admin_users where user_id=driver.user_id and deleted_at is not null and not is_active)
    or not exists(select 1 from public.staff_activity_logs where entity_id=driver.user_id::text and action='remove_staff_account')
    or not exists(select 1 from public.orders where order_number='MT-000113' and delivery_staff_id=driver.user_id)
    then raise exception 'Staff history missing'; end if;
end $$;
select 'PASS staff directory, permissions, suspension, reactivation, archival and history' as result;
rollback;
