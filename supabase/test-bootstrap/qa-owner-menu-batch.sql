-- mala-tang-test only. Exercise PostgREST's database role and existing QA identities.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
create temp table actors as select id from auth.users where email in ('pos@example.com','kitchen@example.com','delivery@example.com');
grant select on actors to authenticated;
set local role authenticated;
create temp table checks (feature text, phase text, endpoint text, unique(feature,phase,endpoint));
do $$
declare
  owner_id uuid:=auth.uid();
  flags jsonb:=public.read_shop_features();
  staff uuid;
  enabled boolean;
  endpoint record;
  detail text;
  unit_id uuid;
  input_id uuid;
  output_id uuid;
  recipe_id uuid;
  category_id uuid;
  phase text;
begin
  if not public.is_admin() or (select count(*) from actors)<>3 then raise exception 'QA fixtures missing'; end if;
  perform public.save_shop_features(flags,'{"inventory_menu":true,"recipes_menu":true,"expenses_enabled":true,"finance_menu":true}');
  insert into public.inventory_units(name,dimension) values ('QA switch unit','custom') returning id into unit_id;
  input_id:=public.create_inventory_resource('QA switch input','seasoning',unit_id);
  output_id:=public.create_inventory_resource('QA switch output','sauce',unit_id);
  insert into public.inventory_recipes(name,output_resource_id,output_quantity,active)
    values ('QA switch recipe',output_id,2,true) returning id into recipe_id;
  insert into public.inventory_recipe_parts(recipe_id,resource_id,base_quantity) values(recipe_id,input_id,4);
  insert into public.expense_categories(name) values('QA switch category') returning id into category_id;
  foreach phase in array array['open','closed','reopened'] loop
    enabled:=phase<>'closed';
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(
      'inventory_menu',enabled,'recipes_menu',enabled,'expenses_enabled',enabled,'finance_menu',enabled));
    for endpoint in select * from (values
      ('inventory_menu','change_inventory_stock($1,$2,4,''stock_in'',12,''QA'')'),
      ('inventory_menu','inventory_history_328(current_date,current_date,null,null)'),
      ('inventory_menu','inventory_low_stock()'),
      ('recipes_menu','produce_inventory_lot_328($3,1,$4,current_date+1)'),
      ('finance_menu','pos_finance_reconciliation(current_date,current_date)'),
      ('finance_menu','shop_finance_daily(current_date,current_date)'),
      ('finance_menu','shop_finance_summary(current_date,current_date)'),
      ('finance_menu','shop_order_profit(current_date,current_date)'),
      ('finance_menu','shop_order_profit_326(current_date,current_date)'),
      ('finance_menu','shop_finance_report_327(current_date,current_date)')
    ) as calls(flag,expr) loop
      begin
        execute 'select * from public.'||endpoint.expr using input_id,unit_id,recipe_id,phase;
        if not enabled then raise exception 'Accepted closed %',endpoint.expr; end if;
      exception when insufficient_privilege then
        get stacked diagnostics detail=pg_exception_detail;
        if enabled or (detail is distinct from endpoint.flag and sqlerrm<>'ร้านปิดรายงานการเงิน') then raise; end if;
      end;
      insert into checks values(endpoint.flag,phase,endpoint.expr);
    end loop;
    update public.inventory_units set name=name where id=unit_id;
    if found<>enabled then raise exception 'Units RLS %',phase; end if;
    insert into checks values('inventory_menu',phase,'unit update');
    update public.inventory_recipes set name=name where id=recipe_id;
    if found<>enabled then raise exception 'Recipe RLS %',phase; end if;
    insert into checks values('recipes_menu',phase,'recipe update');
    update public.expense_categories set name=name where id=category_id;
    if found<>enabled then raise exception 'Category RLS %',phase; end if;
    insert into checks values('expenses_enabled',phase,'expense category update');
  end loop;
  if not exists(select from public.visible_inventory_328() where id=output_id and stock_quantity=4 and cost_per_base_unit=6)
    or not exists(select from public.visible_inventory_328() where id=input_id and stock_quantity=0)
    then raise exception 'Output cost or stock mismatch'; end if;
  -- Disable each parent independently so another closed menu cannot mask a missing guard.
  for endpoint in select * from (values
    ('inventory_menu','inventory_low_stock()'),
    ('recipes_menu','produce_inventory_recipe($1,1)'),
    ('finance_menu','shop_finance_summary(current_date,current_date)')
  ) as calls(flag,expr) loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(endpoint.flag,false));
    begin
      execute 'select * from public.'||endpoint.expr using recipe_id;
      raise exception 'Accepted %',endpoint.expr;
    exception when insufficient_privilege then
      get stacked diagnostics detail=pg_exception_detail;
      if detail is distinct from endpoint.flag then raise; end if;
    end;
    if endpoint.flag<>'finance_menu' then perform public.shop_finance_summary(current_date,current_date); end if;
    if endpoint.flag<>'inventory_menu' then perform public.inventory_low_stock(); end if;
    if endpoint.flag<>'recipes_menu' and not exists(select from public.inventory_recipes where id=recipe_id)
      then raise exception 'Independent recipes hidden'; end if;
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object(endpoint.flag,true));
    insert into checks values(endpoint.flag,'isolated',endpoint.expr);
  end loop;
  for staff in select id from actors loop
    perform set_config('request.jwt.claim.sub',staff::text,true);
    begin
      perform public.shop_finance_summary(current_date,current_date);
      raise exception 'Staff read finance' using errcode='XX000';
    exception when raise_exception or insufficient_privilege then
      if sqlerrm<>'Permission denied' then raise; end if;
    end;
    if exists(select from public.inventory_recipes where id=recipe_id)
      or exists(select from public.expense_categories where id=category_id)
      then raise exception 'Staff read private data'; end if;
    insert into checks values('staff','reopened',staff::text);
  end loop;
  perform set_config('request.jwt.claim.sub',owner_id::text,true);
  perform public.save_shop_features(public.read_shop_features(),flags);
  if public.read_shop_features() is distinct from flags then raise exception 'Flags drift'; end if;
end $$;
select phase,count(*) as passed from checks group by phase;
rollback;
