-- Test project only. Configuration, sessions and any expired-session cleanup roll back.
begin;
update public.sales_configuration set pos_enabled=true,customer_display=true where id=1;
do $qa$
declare
  driver text;
  actor uuid;
  screen uuid := gen_random_uuid();
  sample jsonb := '{"items":[{"name":"QA","qty":1,"amount":1500}],"total":1200}';
  permitted boolean;
begin
  foreach driver in array array['pos','owner','kitchen','delivery'] loop
    select id into strict actor from auth.users where email=driver||'@example.com';
    perform set_config('request.jwt.claim.sub',actor::text,true);
    set local role authenticated;
    begin
      permitted:=public.publish_pos_display(screen,sample);
    exception when raise_exception then
      if sqlerrm <> 'Forbidden' then raise; end if;
      permitted:=false;
    end;
    reset role;
    if permitted is distinct from (driver in ('pos','owner')) then
      raise exception 'Unexpected publish result for %',driver;
    end if;
    if permitted and public.read_pos_display(screen) is distinct from sample then
      raise exception 'Published display differs';
    end if;
    screen:=gen_random_uuid();
  end loop;
end
$qa$;
rollback;
