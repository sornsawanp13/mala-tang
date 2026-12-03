-- mala-tang-test: selling while management screens are hidden must keep the financial trail.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
do $$
declare flags jsonb; item uuid; result jsonb; sale uuid; entry jsonb; series jsonb;
  stock_before numeric; report_day date:=(now() at time zone 'Asia/Bangkok')::date;
begin
  flags:=public.read_shop_features();
  if not public.is_admin() then raise exception 'Missing QA owner';end if;
  select id,stock_quantity into strict item,stock_before from public.products where name='QA TEST ONLY — น้ำเปล่า' and price=15;
  if stock_before is null or stock_before<1 or not exists(select 1 from public.inventory_costs where product_id=item and unit_cost=3) then raise exception 'Missing QA stock or cost fixture';end if;
  select jsonb_object_agg(key,false) into series from jsonb_object_keys(flags) as key where left(key,7)='report_';
  perform public.save_shop_features(flags,series||'{"show_costs":false,"finance_menu":false,"inventory_menu":false,"recipes_menu":false,"sales_goals":false}');
  result:=public.create_customer_order_326(jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),'customer_name','QA hidden finance','payment_method','cash','order_service','takeaway','bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',item,'quantity',1))));
  sale:=(result->>'order_id')::uuid;
  perform public.accept_customer_order(sale);
  if public.confirm_cash_payment(sale) is not true then raise exception 'Missing payment';end if;
  if (select stock_quantity from public.products where id=item)<>stock_before-1 or (select sum(quantity_change) from public.stock_movements where order_id=sale) is distinct from -1 then raise exception 'Stock mismatch';end if;
  if not exists(select 1 from public.order_cost_snapshots where order_id=sale and cost_complete and total_cost=3) then raise exception 'Cost snapshot mismatch';end if;
  perform public.save_shop_features(public.read_shop_features(),flags);
  select row into strict entry from jsonb_array_elements(public.shop_finance_report_327(report_day,report_day)->'orders') row where row->>'id'=sale::text;
  if (entry->>'revenue')::numeric is distinct from 15 or (entry->>'gross_profit')::numeric is distinct from 12 then raise exception 'Finance mismatch';end if;
end $$;
select 'paid sale, stock ledger, cost snapshot and restored reports verified' as result;
rollback;
