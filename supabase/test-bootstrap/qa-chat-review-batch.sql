-- Only mala-tang-test. Temporary hashes on one QA fixture roll back.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table qa_context as
  select id,order_number,encode(extensions.gen_random_bytes(32),'hex') as token
  from public.orders where order_number ='MT-000247';
update public.orders o set tracking_token_hash=encode(extensions.digest(q.token,'sha256'),'hex')
from qa_context q where o.id=q.id;
insert into public.order_chat_messages(order_id,sender_type,message) select id,'customer','QA' from qa_context;
grant select on qa_context to anon,authenticated;
create temp table checks (test text primary key);
grant insert,select on checks to anon,authenticated;
set local role authenticated;
select public.save_shop_features(public.read_shop_features(),'{"chat_enabled":true,"reviews_enabled":true,"review_reply":true,"driver_reviews":true}');
set local role anon;
do $$
declare
  delivery record;
  phase text;
begin
  select * into strict delivery from qa_context where order_number='MT-000247';
  foreach phase in array array['open','closed','reopened'] loop
    set local role authenticated;
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('chat_enabled',phase<>'closed','reviews_enabled',phase<>'closed'));
    set local role anon;
    if (jsonb_array_length(public.list_customer_chat_messages(delivery.id,delivery.token))>0)<>(phase<>'closed') then raise exception 'Chat %',phase; end if;
    insert into checks values('chat '||phase);
    if (jsonb_array_length(public.list_public_order_reviews())>0)<>(phase<>'closed') then raise exception 'Review visibility %',phase; end if;
    insert into checks values('reviews '||phase);
    begin
      perform public.submit_verified_order_review(delivery.id,delivery.token,5,4,'QA');
      if phase='closed' then raise exception 'Reviews allowed'; end if;
      raise sqlstate 'QA001';
    exception when sqlstate 'QA001' then null;
      when raise_exception then if phase<>'closed' or sqlerrm<>'ร้านปิดรับรีวิว' then raise; end if;
    end;
    insert into checks values('submit '||phase);
  end loop;
  set local role authenticated;
  perform public.save_shop_features(public.read_shop_features(),'{"driver_reviews":false}');
  set local role anon;
  begin
    perform public.submit_verified_order_review(delivery.id,delivery.token,5,4,'QA');
    raise exception 'Driver rating allowed';
  exception when raise_exception then if sqlerrm<>'ร้านปิดรีวิวการจัดส่ง' then raise; end if; end;
  insert into checks values('driver blocked');
  begin
    if not public.submit_order_review(delivery.id,delivery.token,5,'QA') then raise exception 'Legacy review failed'; end if;
    raise sqlstate 'QA001';
  exception when sqlstate 'QA001' then null; end;
  insert into checks values('legacy food allowed');
  set local role authenticated;
  perform public.save_shop_features(public.read_shop_features(),'{"driver_reviews":true}');
  set local role anon;
  begin
    if not public.submit_verified_order_review(delivery.id,delivery.token,5,4,'QA') then raise exception 'Driver review failed'; end if;
    raise sqlstate 'QA001';
  exception when sqlstate 'QA001' then null; end;
  insert into checks values('driver reopened');
  set local role authenticated;
  perform public.save_shop_features(public.read_shop_features(),'{"driver_reviews":false}');
  set local role anon;
  if not public.submit_verified_order_review(delivery.id,delivery.token,5,null,'QA') then raise exception 'Food review failed'; end if;
  insert into checks values('food allowed');
end $$;
set local role authenticated;
do $$
declare
  review_id uuid;
  phase text;
begin
  select id into strict review_id from public.order_reviews where order_id=(select id from qa_context where order_number='MT-000247') and delivery_rating is null;
  foreach phase in array array['open','parent','child','reopened'] loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('reviews_enabled',phase<>'parent','review_reply',phase<>'child'));
    begin
      if not public.manage_order_review(review_id,phase,false) then raise exception 'Missing review'; end if;
      if phase in ('parent','child') then raise exception 'Reply accepted'; end if;
    exception when raise_exception then if phase not in ('parent','child') or sqlerrm<>'ร้านปิดการตอบรีวิว' then raise; end if; end;
    insert into checks values('reply '||phase);
  end loop;
end $$;
select count(*) as passed from checks;
rollback;
