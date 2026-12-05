-- Auth supplies app_metadata. Public signups cannot set this provisioning record.
create function public.provision_shop_staff() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  spec jsonb := new.raw_app_meta_data->'shop_staff';
  actor uuid := (spec->>'owner_id')::uuid;
  login text := spec->>'username';
  label text := btrim(spec->>'display_name');
begin
  perform 1 from public.admin_users where user_id=actor and role='owner'
    and is_active and deleted_at is null and not must_change_password for share;
  if not found then raise exception 'Owner unavailable'; end if;
  if public.valid_staff_username(login) is not true or label is null or length(label) not between 1 and 100
    or public.valid_staff_permissions(spec->'permissions') is not true then
    raise exception 'Invalid staff details';
  end if;
  insert into public.admin_users(user_id,username,display_name,role,permissions,is_active,must_change_password,created_by)
    values(new.id,login,label,'staff',spec->'permissions',true,true,actor);
  insert into public.staff_activity_logs(actor_user_id,action,entity_type,entity_id,new_data)
    values(actor,'create_staff_account','staff',new.id::text,jsonb_build_object('username',login,'display_name',label,'permissions',spec->'permissions'));
  return new;
end $$;
revoke all on function public.provision_shop_staff() from public,anon,authenticated;
create trigger provision_shop_staff after insert on auth.users for each row
  when (new.raw_app_meta_data ? 'shop_staff') execute function public.provision_shop_staff();

-- Called by the Edge worker only after Auth accepts the user's new password.
create or replace function public.finish_staff_password_change(p_user_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  update public.admin_users set must_change_password=false,password_changed_at=now(),updated_at=now()
    where user_id=p_user_id and role='staff' and is_active and deleted_at is null and must_change_password;
  if not found then return false; end if;
  insert into public.staff_activity_logs(actor_user_id,action,entity_type,entity_id)
    values(p_user_id,'change_password','staff',p_user_id::text);
  return true;
end $$;
revoke all on function public.finish_staff_password_change(uuid) from public,anon,authenticated;
grant execute on function public.finish_staff_password_change(uuid) to service_role;
