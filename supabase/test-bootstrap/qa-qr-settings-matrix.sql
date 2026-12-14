-- mala-tang-test only. Exercise the owner form together with global feature switches.
-- No checkout, uploads, real recipients or bank access.
begin;
do $qa$
declare
  owner_id uuid; initial jsonb; saved jsonb; cfg jsonb; got jsonb; expected text; n int:=0;
  enable_static boolean; enable_dynamic boolean; master boolean; sound boolean; preferred text;
  q text:='00020101021130470016A0000006770101120115'||repeat('0',15)||'0204TEST53037645802TH6304FABE';
begin
  select user_id into strict owner_id from public.admin_users where role='owner' and is_active and deleted_at is null limit 1;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  initial:=public.read_shop_features();
  if initial->'cash_enabled' is distinct from 'true'::jsonb then raise exception 'Expected cash enabled on test'; end if;
  foreach enable_static in array array[false,true] loop
    foreach enable_dynamic in array array[false,true] loop
      foreach preferred in array array['static','dynamic'] loop
        cfg:=jsonb_build_object('accounts',jsonb_build_array(
          jsonb_build_object('label','Static','bank','QA A','code',q,'target',''),
          jsonb_build_object('label','Dynamic','bank','QA B','code','','target',repeat('0',10))),
          'primary',preferred,'fallback',case when preferred='dynamic' then 'static' else 'dynamic' end,
          'staticEnabled',enable_static,'dynamicEnabled',enable_dynamic,'apiEnabled',false,'staticIndex',0,'dynamicIndex',1);
        update public.payment_configuration set qr_enabled=false,qr_profiles=cfg where id=1;
        expected:=case when enable_static and (preferred='static' or not enable_dynamic) then 'S'||encode(convert_to(q,'UTF8'),'hex')
                 when enable_dynamic then repeat('0',10) end;
        foreach master in array array[false,true] loop
          if master and expected is null then continue; end if;
          foreach sound in array array[false,true] loop
            perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('sound_enabled',sound,'qr_enabled',master));
            saved:=public.read_shop_features();
            got:=public.read_payment_channels();
            if saved is distinct from initial||jsonb_build_object('sound_enabled',sound,'qr_enabled',master)
               or got is distinct from jsonb_build_object('cash_enabled',true,'qr_enabled',master,'pos_qr_enabled',master)
               or not exists(select from public.payment_configuration where id=1 and qr_profiles=cfg
                 and qr_resolved is not distinct from expected and bank_name=case when left(expected,1)='S' then 'QA A' else 'QA B' end)
              then raise exception 'Unexpected switch, bank or recipient change at %',n;end if;
            n:=n+1;
          end loop;
        end loop;
      end loop;
    end loop;
  end loop;
  if n<>28 then raise exception 'Missing checks';end if;
end $qa$;
set constraints all immediate;
select 'PASS 28 payment settings combinations' as result;
rollback;
