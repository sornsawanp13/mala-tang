-- Verify the application's staff directory, report and cost entry points with ordinary authenticated grants.
begin;
create temp table qa_roles as select id,split_part(email,'@',1) as name from auth.users where email in ('owner@example.com','pos@example.com','kitchen@example.com','delivery@example.com');
grant select on qa_roles to authenticated;
set local role authenticated;
do $$
declare actor record; visible boolean; allowed boolean; granted boolean;
begin
  if (select count(*) from qa_roles)<>4 then raise exception 'Missing QA role';end if;
  for actor in select * from qa_roles loop
    perform set_config('request.jwt.claim.sub',actor.id::text,true);
    allowed:=actor.name='owner';
    begin
      select exists(select 1 from public.inventory_costs) into visible;
    exception when insufficient_privilege then visible:=false;
    end;
    if visible is distinct from allowed then raise exception 'Cost visibility: %',actor.name;end if;
    begin
      perform public.shop_finance_report_327(current_date,current_date);
      granted:=true;
    exception when insufficient_privilege then granted:=false;
    end;
    if granted is distinct from allowed then raise exception 'Finance visibility: %',actor.name;end if;
    begin
      perform public.list_staff_accounts();
      granted:=true;
    exception when insufficient_privilege then granted:=false;
      when raise_exception then
        if lower(sqlerrm) not in ('forbidden','permission denied','owner required') then raise;end if;
        granted:=false;
    end;
    if granted is distinct from allowed then raise exception 'Staff directory visibility: %',actor.name;end if;
  end loop;
end $$;
reset role;
select 'four roles checked across three private read paths' as result;
rollback;
