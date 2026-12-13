-- Only for mala-tang-test. No remote payment or persistent changes.
begin;
update public.payment_configuration set promptpay_target=repeat('0',10),cash_enabled=true,qr_enabled=true where id=1;
create temp table actors as
select distinct on (p) p,user_id from public.admin_users
cross join unnest(array['owner','collect_pos_payments','manage_orders','deliver_orders']) p
where is_active and deleted_at is null and
((role='owner' and p='owner') or (role='staff' and p<>'owner' and permissions->>p='true'))
order by p,user_id;
grant select on actors to authenticated;
set local role authenticated;
do $qa$
declare a record; f jsonb; v jsonb; k text; saved jsonb; n int:=0; denied int:=0;
begin
 if (select count(distinct user_id) from actors)<>4 then raise exception 'Need four different active test actors'; end if;
 for a in select * from actors order by (p='owner') desc loop
  perform set_config('request.jwt.claim.sub',a.user_id::text,true);
  f:=public.read_shop_features();
  for k in select jsonb_object_keys(f) loop
   for v in select value from jsonb_array_elements(case when k='slip_mode' then '["none","optional","required"]'::jsonb else '[false,true]'::jsonb end) loop
    if a.p='owner' then
     saved:=public.save_shop_features(f,jsonb_build_object(k,v));
     if saved is distinct from (f||jsonb_build_object(k,v)) or public.read_shop_features() is distinct from saved then raise exception 'Incorrect switch %',k; end if;
     if public.save_shop_features(saved,jsonb_build_object(k,f->k)) is distinct from f then raise exception 'Restore failed %',k; end if;
     n:=n+1;
    else
     begin
      perform public.save_shop_features(f,jsonb_build_object(k,v));
      raise exception 'Unexpected staff save %',k using errcode='XX000';
     exception when insufficient_privilege then denied:=denied+1; end;
    end if;
   end loop;
  end loop;
 end loop;
 if n<>141 or denied<>423 then raise exception 'Incomplete %, %',n,denied; end if;
end $qa$;
select 141 as owner_readbacks,423 as staff_denials;
rollback;
