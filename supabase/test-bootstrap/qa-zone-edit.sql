-- Test-only reversible owner edit and quote. Synthetic coordinates and fee
-- exist only in this transaction. No real delivery or order is created.
begin;
select set_config('request.jwt.claim.sub',(
  select user_id::text from public.admin_users
  where role='owner' and is_active and deleted_at is null and not must_change_password limit 1
),true);
set local role authenticated;
do $check$
declare
  z public.delivery_service_zones%rowtype;
  flags jsonb:=public.read_shop_features();
  amount numeric;
begin
  if public.is_admin() is not true then raise exception 'Owner fixture needed'; end if;
  perform public.save_shop_features(flags,'{"online_enabled":true,"delivery_enabled":true,"zone_limits":true,"charge_delivery":true}');
  insert into public.delivery_service_zones(name,boundary,delivery_fee,is_active)
    values('QA boundary','[[1,1],[1,2],[2,1]]',15,false) returning * into strict z;
  update public.delivery_service_zones
  set name='QA revised',delivery_fee=20,boundary='[[1,1],[1,3],[3,1]]',is_active=true,updated_at=z.updated_at+interval '1 second'
  where id=z.id and updated_at=z.updated_at and not is_active;
  if not found then raise exception 'Unable to update inactive zone'; end if;
  update public.delivery_service_zones set delivery_fee=35 where id=z.id and updated_at=z.updated_at;
  if found then raise exception 'Stale edit accepted'; end if;
  select (public.read_delivery_zone_quote(1.2,2.2)->>'delivery_fee')::numeric into amount;
  if amount is distinct from 20 then raise exception 'New fee or coordinates not applied'; end if;
  update public.delivery_service_zones set is_active=false where id=z.id;
  if (public.read_delivery_zone_quote(1.2,2.2)->>'serviceable')::boolean is distinct from false then
    raise exception 'Inactive zone still available';
  end if;
end $check$;
set constraints all immediate;
select 'owner edit, stale update rejection, new quote and deactivation' as result;
rollback;
