-- Run only on mala-tang-test. All resources, units, lots and movements roll back.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
set local role authenticated;
do $$
declare
  base uuid;
  carton uuid;
  input uuid;
  output uuid;
  batch uuid;
  lot uuid;
  row_data public.inventory_resources%rowtype;
begin
  insert into public.inventory_units(name,dimension) values ('QA 328 portion','custom') returning id into base;
  input:=public.create_inventory_resource('QA 328 garlic','seasoning',base);
  output:=public.create_inventory_resource('QA 328 sauce','sauce',base);
  perform public.save_inventory_conversion_328('resource',input,'QA 328 carton',10);
  select id into strict carton from public.inventory_units where name='QA 328 carton';
  perform public.change_stock_328('resource',input,2,'stock_in',carton,40,'QA receipt','QA-A',current_date+5);
  perform public.change_stock_328('resource',input,1,'stock_in',carton,50,'QA receipt','QA-B',current_date+10);
  select * into strict row_data from public.visible_inventory_328() where id=input;
  if row_data.stock_quantity is distinct from 30 or row_data.cost_per_base_unit is distinct from 3 then raise exception 'Weighted cost or unit conversion mismatch'; end if;
  select id into strict lot from public.inventory_lots_328 where item_id=input and lot_code='QA-A';
  perform public.update_inventory_lot_328(lot,'QA-A amended',current_date+6);
  perform public.change_stock_328('resource',input,1,'stock_out',carton,null,'QA kitchen issue',null,null,lot);
  perform public.change_stock_328('resource',input,2,'waste',base,null,'QA damaged',null,null,lot);
  perform public.change_stock_328('resource',input,-1,'adjustment',base,null,'QA count',null,null,lot);
  if (select remaining from public.inventory_lots_328 where id=lot and expires_on=current_date+6) is distinct from 7 then raise exception 'Lot balance incorrect'; end if;
  insert into public.inventory_recipes(name,output_resource_id,output_quantity,active) values ('QA test sauce',output,2,true) returning id into batch;
  insert into public.inventory_recipe_parts(recipe_id,resource_id,base_quantity) values(batch,input,4);
  perform public.produce_inventory_lot_328(batch,2,'QA-SAUCE',current_date+3);
  if (select stock_quantity from public.visible_inventory_328() where id=input) is distinct from 9 then raise exception 'Recipe did not consume 8'; end if;
  select * into strict row_data from public.visible_inventory_328() where id=output;
  if row_data.stock_quantity is distinct from 4 or row_data.cost_per_base_unit is distinct from 6 then raise exception 'Recipe output quantity/cost incorrect'; end if;
  if (select remaining from public.inventory_lots_328 where item_id=output and lot_code='QA-SAUCE') is distinct from 4 then raise exception 'Output lot mismatch'; end if;
end $$;
rollback;
