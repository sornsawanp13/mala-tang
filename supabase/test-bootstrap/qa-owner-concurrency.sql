-- mala-tang-test. Isolate two inactive test owners in one rollback.
-- Reproduce two tabs loaded at the same price. No auth login or new users.
begin;
do $test$
declare
  actors uuid[];
  original numeric;
  n int;
  second_owner public.admin_users%rowtype;
  previous jsonb;
begin
  select array_agg(user_id order by user_id) into actors from public.admin_users a
    where role='owner' and username like 'qa%' and not is_active and deleted_at is null and not must_change_password
    and not exists(select from auth.sessions s where s.user_id=a.user_id);
  if cardinality(actors) is distinct from 2 then raise exception 'Two idle QA owners required'; end if;
  update public.admin_users set is_active=true where user_id=any(actors);
  select * into strict second_owner from public.admin_users where user_id=actors[2];
  perform set_config('request.jwt.claim.sub',actors[1]::text,true);
  set local role authenticated;
  select price_per_100g into strict original from public.shop_settings where id=1;
  previous:=public.read_shop_features();
  update public.shop_settings set price_per_100g=original+1 where id=1 and price_per_100g=original;
  if not found then raise exception 'First write missing';end if;
  begin
    perform public.update_staff_account(second_owner.user_id,second_owner.username,second_owner.display_name,second_owner.permissions,false);
    raise exception 'Staff editor accepted an owner' using errcode='XX000';
  exception when raise_exception then null; end;
  perform set_config('request.jwt.claim.sub',actors[2]::text,true);
  if public.is_admin() is not true then raise exception 'Second owner unavailable'; end if;
  update public.shop_settings set price_per_100g=original+2 where id=1 and price_per_100g=original;
  get diagnostics n=row_count;
  if n<>0 then raise exception 'A stale edit overwrote a price';end if;
  perform public.save_shop_features(previous,jsonb_build_object('food_notes',not (previous->>'food_notes')::boolean));
  if (select price_per_100g from public.shop_settings where id=1) is distinct from original+1
    or public.read_shop_features()->'food_notes' is not distinct from previous->'food_notes'
    then raise exception 'Either price or note toggle lost';end if;
  update public.shop_settings set price_per_100g=original+2 where id=1 and price_per_100g=original+1;
  if not found then raise exception 'Refreshed second write failed';end if;
  reset role;
end $test$;
set constraints all immediate;
select 'two owner roles, staff editor refusal, stale price blocked and refreshed edit saved' result;
rollback;
