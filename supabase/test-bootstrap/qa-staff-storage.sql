-- Read real file metadata via RLS. No storage objects are written.
begin;
create temp table actors as select id,split_part(email,'@',1) as actor
from auth.users where email in ('owner@example.com','kitchen@example.com','pos@example.com','delivery@example.com');
create temp table results(actor text, phase text, images int, slips int, proofs int);
grant select on actors to authenticated;
grant insert on results to authenticated;
do $$
declare a record; phase text; n int; attached int; slips int; proofs int;
begin
  select count(*) into attached from storage.objects s where bucket_id='chat-images'
    and exists(select from public.order_chat_messages m where m.image_path=s.name);
  if attached=0 or (select count(*) from actors)<>4 then raise exception 'Missing fixtures'; end if;
  foreach phase in array array['enabled','uploads_off','chat_off','reopened','first_login'] loop
    update public.shop_settings set chat_enabled=phase<>'chat_off' where id=1;
    update public.sales_configuration set chat_images=phase<>'uploads_off' where id=1;
    if phase='first_login' then
      update public.admin_users set must_change_password=true where user_id in (select id from actors);
    end if;
    for a in select * from actors loop
      perform set_config('request.jwt.claim.sub',a.id::text,true);
      set local role authenticated;
      select count(*) filter(where bucket_id='chat-images'),
             count(*) filter(where bucket_id='payment-slips'),
             count(*) filter(where bucket_id='delivery-proofs')
        into n, slips, proofs from storage.objects;
      if n<>(case when a.actor in ('kitchen','owner') and phase not in ('chat_off','first_login')
                 then attached else 0 end) then raise exception 'chat RLS % % %',phase,a.actor,n; end if;
      if (slips>0) is distinct from (a.actor='owner' and phase<>'first_login') then
        raise exception 'slip RLS % %',phase,a.actor; end if;
      if (phase='first_login' or a.actor in ('kitchen','pos')) and proofs>0 then
        raise exception 'proof RLS % %',phase,a.actor; end if;
      if phase in ('chat_off','first_login') and exists(select from public.order_chat_messages) then
        raise exception 'direct chat read % %',phase,a.actor; end if;
      insert into results values(a.actor,phase,n,slips,proofs);
      reset role;
    end loop;
  end loop;
end $$;
select phase,count(*) actors,sum(images) visible_images,sum(slips) visible_slips,sum(proofs) visible_proofs
from results group by phase order by phase;
rollback;
