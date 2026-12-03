begin;
create temp table qa_feature_staff as select u.id,u.email from auth.users u where email in ('pos@example.com','delivery@example.com','kitchen@example.com');
grant select on qa_feature_staff to authenticated;
set local role authenticated;
do $$
declare actor record; baseline jsonb:=public.read_shop_features(); touched integer;
begin
 if (select count(*) from qa_feature_staff)<>3 then raise exception 'Missing fixtures';end if;
 for actor in select * from qa_feature_staff loop
  perform set_config('request.jwt.claim.sub',actor.id::text,true);
  begin
   perform public.save_shop_features(baseline,'{"online_enabled":false}');
   raise exception 'Staff used owner RPC: %',actor.email using errcode='XX000';
  exception when insufficient_privilege then null;end;
  begin update public.sales_configuration set online_enabled=not online_enabled where id=1;
   get diagnostics touched=row_count;if touched<>0 then raise exception 'Staff changed sales';end if;
  exception when insufficient_privilege then null; end;
  begin update public.payment_configuration set cash_enabled=not cash_enabled where id=1;
   get diagnostics touched=row_count;if touched<>0 then raise exception 'Staff changed payments';end if;
  exception when insufficient_privilege then null; end;
  begin update public.shop_settings set chat_enabled=not chat_enabled where id=1;
   get diagnostics touched=row_count;if touched<>0 then raise exception 'Staff changed chat';end if;
  exception when insufficient_privilege then null; end;
  begin update public.sauce_settings set is_enabled=not is_enabled where id=1;
   get diagnostics touched=row_count;if touched<>0 then raise exception 'Staff changed sauces';end if;
  exception when insufficient_privilege then null; end;
  if baseline is distinct from public.read_shop_features() then raise exception 'Unexpected feature change';end if;
 end loop;
 if has_function_privilege('anon','public.save_shop_features(jsonb,jsonb)','execute') then raise exception 'Anonymous settings write grant';end if;
end $$;
select 'passed: three staff roles x five write paths and anonymous RPC grant' result;
rollback;
