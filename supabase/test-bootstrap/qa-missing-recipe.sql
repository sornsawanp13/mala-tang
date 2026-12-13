begin;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='owner' and is_active and not must_change_password and deleted_at is null limit 1),true);
set local role authenticated;
do $$
declare id uuid;
begin
  foreach id in array array[null::uuid,gen_random_uuid()] loop
    begin
      perform public.produce_inventory_lot_328(id,1,null,null);
      raise exception 'Unexpected production request' using errcode='XX000';
    exception when raise_exception then
      if sqlerrm<>'ไม่พบสูตรผลิต กรุณาเลือกสูตรใหม่' then raise; end if;
    end;
  end loop;
end $$;
select 'missing and stale recipes rejected' as result;
rollback;
