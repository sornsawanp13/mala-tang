-- Use the signed-in user's current session. A token from before a suspension
-- or password reset must not regain access after a staff account is re-enabled.
create function private.current_shop_session_valid()
returns boolean language plpgsql stable security definer set search_path = ''
as $$
declare
  session_key text := auth.jwt()->>'session_id';
begin
  if auth.uid() is null then return false; end if;
  -- Direct database maintenance and transaction tests have no web JWT.
  if session_user = 'postgres' and auth.jwt() is null then return true; end if;
  if coalesce(session_key,'') !~* '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' then return false; end if;
  return exists (
    select 1 from auth.sessions s
    where s.id=session_key::uuid and s.user_id=auth.uid()
      and (s.not_after is null or s.not_after>now())
      and not exists (
        select 1 from public.staff_session_revocations r
        where r.user_id=s.user_id and r.created_at>=s.created_at
      )
  );
end;
$$;
revoke all on function private.current_shop_session_valid() from public,anon;
grant execute on function private.current_shop_session_valid() to authenticated;

alter policy "Admin read own account" on public.admin_users
  using (user_id=(select auth.uid()) and (select private.current_shop_session_valid()));

-- Keep each existing role/ownership condition and all current signatures.
do $$
declare
  item record;
  original text;
  revised text;
begin
  for item in select * from (values
    ('public.has_permission(text)', 'SELECT EXISTS (', 'SELECT private.current_shop_session_valid() AND EXISTS ('),
    ('public.is_admin()', 'SELECT EXISTS (', 'SELECT private.current_shop_session_valid() AND EXISTS ('),
    ('public.is_staff_account_ready()', 'SELECT EXISTS (', 'SELECT private.current_shop_session_valid() AND EXISTS ('),
    ('public.can_access_delivery_order(uuid)', 'auth.uid() IS NOT NULL', 'private.current_shop_session_valid() AND auth.uid() IS NOT NULL'),
    ('public.get_my_staff_account()', 'WHERE user_id = auth.uid()', 'WHERE private.current_shop_session_valid() AND user_id = auth.uid()'),
    ('public.record_staff_login(uuid)', 'IF auth.uid() IS NULL', 'IF NOT private.current_shop_session_valid() OR auth.uid() IS NULL'),
    ('public.register_staff_account(uuid,text,text,jsonb,uuid)', 'IF auth.uid() IS NULL', 'IF NOT public.is_admin() OR auth.uid() IS NULL'),
    ('public.require_staff_password_change(uuid,uuid)', 'IF auth.uid() IS NULL', 'IF NOT public.is_admin() OR auth.uid() IS NULL')
  ) x(signature,fragment,replacement) loop
    original := pg_get_functiondef(item.signature::regprocedure);
    if array_length(string_to_array(original,item.fragment),1) is distinct from 2 then
      raise exception 'Unexpected definition of %',item.signature;
    end if;
    revised := replace(original,item.fragment,item.replacement);
    execute revised;
  end loop;
end;
$$;
