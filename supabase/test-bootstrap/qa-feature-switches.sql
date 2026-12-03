-- Isolated test shop only. All setting and audit writes are rolled back.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table qa_staff_ids as select email,id from auth.users where email in ('pos@example.com','kitchen@example.com','delivery@example.com');
create temp table qa_results(test text primary key);
do $$
declare initial jsonb:=public.read_shop_features(); k text; wanted jsonb; actual jsonb; actor record;
begin
 if not public.is_admin() or initial is null then raise exception 'Missing test owner or settings';end if;
 for k in select jsonb_object_keys(initial) loop
   wanted:=case when k='slip_mode' then to_jsonb(case when initial->>k='required' then 'optional' else 'required' end) else to_jsonb(not (initial->>k)::boolean) end;
   actual:=public.save_shop_features(initial,jsonb_build_object(k,wanted));
   if actual->k is distinct from wanted or actual-k is distinct from initial-k then raise exception 'Toggle failed: %',k;end if;
   if not exists(select 1 from public.staff_activity_logs where action='feature_change' and actor_user_id=auth.uid() and new_data->k=wanted and old_data->k=initial->k) then raise exception 'Audit missing: %',k;end if;
   perform public.save_shop_features(actual,jsonb_build_object(k,initial->k));
   insert into qa_results values ('switch:'||k);
 end loop;
 begin
  perform public.save_shop_features(initial,'{"cash_enabled":false,"qr_enabled":false}');
  raise exception 'Expected payment rejection' using errcode='XX000';
 exception when raise_exception then insert into qa_results values('no payment method rejected');end;
 begin
  perform public.save_shop_features(initial,'{"disable_rls":true}');
  raise exception 'Unknown switch accepted' using errcode='XX000';
 exception when raise_exception then insert into qa_results values('security key rejected');end;
 begin
  perform public.save_shop_features('{}','{"cash_enabled":true}');
  raise exception 'Stale values accepted' using errcode='XX000';
 exception when raise_exception then insert into qa_results values('stale save rejected');end;
 for actor in select * from qa_staff_ids loop
  perform set_config('request.jwt.claim.sub',actor.id::text,true);
  begin
   perform public.save_shop_features(initial,'{}');
   raise exception 'Staff write accepted' using errcode='XX000';
  exception when insufficient_privilege then insert into qa_results values('staff denied:'||actor.email);end;
 end loop;
 if (select count(*) from qa_staff_ids)<>3 then raise exception 'Missing test roles';end if;
end $$;
select count(*) as passed,count(*) filter(where test like 'switch:%') as switches from qa_results;
rollback;
