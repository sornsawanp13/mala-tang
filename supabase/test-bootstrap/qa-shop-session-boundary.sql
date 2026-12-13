-- Only an inactive test fixture is reactivated inside the rollback.
begin;
do $$
declare actor uuid;
begin
  select user_id into strict actor from public.admin_users
    where role='staff' and not is_active and not must_change_password and deleted_at is null
      and username like 'qa%' and permissions->>'view_orders'='true'
      and not exists(select from auth.sessions s where s.user_id=admin_users.user_id);
  update public.admin_users set is_active=true where user_id=actor;
  perform set_config('request.jwt.claims',jsonb_build_object(
    'sub',actor,'role','authenticated','session_id',gen_random_uuid())::text,true);
end $$;
set local role authenticated;

do $$
declare
  scenario text;
begin
  foreach scenario in array array['expired','absent','malformed'] loop
    if scenario='absent' then
      perform set_config('request.jwt.claims',(auth.jwt()-'session_id')::text,true);
    elsif scenario='malformed' then
      perform set_config('request.jwt.claims',(auth.jwt()||'{"session_id":"invalid"}'::jsonb)::text,true);
    end if;
    if auth.uid() is null then raise exception 'Test identity missing'; end if;
    if public.is_staff_account_ready() or public.has_permission('view_orders')
       or public.get_my_staff_account() is not null
       or exists(select 1 from public.admin_users where user_id=auth.uid())
       or exists(select 1 from public.orders)
       or exists(select 1 from storage.objects where bucket_id in ('delivery-proofs','payment-slips','chat-images'))
    then raise exception 'Unexpected access for %',scenario; end if;
  end loop;
end $$;
select 'expired, missing and malformed session claims rejected' as result;
rollback;
