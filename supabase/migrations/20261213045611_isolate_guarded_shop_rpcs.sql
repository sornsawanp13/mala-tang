-- Keep the existing public OIDs, RLS dependencies, argument names, defaults,
-- return types and grants. Privileged implementations belong outside the Data API.
-- The invoker bodies are bound at DDL time. Clients need EXECUTE on the exact
-- target but no schema USAGE, CREATE, or table grants.
create schema shop_internal;
revoke all on schema shop_internal from public, anon, authenticated, service_role;
alter default privileges in schema shop_internal revoke execute on functions from public;

do $isolate$
declare
  item record;
  fn pg_catalog.pg_proc%rowtype;
  inner_id text;
  call_args text;
  wrapper text;
  body text;
  count_done int := 0;
begin
  for item in select * from (values
    ('public.accept_customer_order(uuid)', false),
    ('public.assign_delivery_staff(uuid, uuid)', false),
    ('public.can_access_delivery_order(uuid)', false),
    ('public.can_manage_staff()', false),
    ('public.can_upload_delivery_proof(uuid)', false),
    ('public.cancel_customer_order(uuid, text, text)', true),
    ('public.change_inventory_stock(uuid, uuid, numeric, text, numeric, text)', false),
    ('public.change_stock_328(text, uuid, numeric, text, uuid, numeric, text, text, date, uuid)', false),
    ('public.complete_driver_order(uuid)', false),
    ('public.complete_paid_order(uuid)', false),
    ('public.confirm_cash_payment(uuid)', false),
    ('public.confirm_cod_payment(uuid)', false),
    ('public.create_inventory_resource(text, text, uuid)', false),
    ('public.driver_confirm_cash_payment(uuid)', false),
    ('public.driver_prepare_qr_payment(uuid)', false),
    ('public.get_my_staff_account()', false),
    ('public.has_delivery_proof(uuid)', false),
    ('public.has_permission(text)', false),
    ('public.inventory_history_328(date, date, text, uuid)', false),
    ('public.inventory_low_stock()', false),
    ('public.is_admin()', false),
    ('public.is_staff_account_ready()', false),
    ('public.link_recipe_catalog_328(text, uuid)', false),
    ('public.list_customer_chat_messages(uuid, text)', true),
    ('public.list_public_order_reviews()', true),
    ('public.list_staff_accounts()', false),
    ('public.list_staff_chat_messages(uuid)', false),
    ('public.manage_order_review(uuid, text, boolean)', false),
    ('public.mark_cod_order_ready(uuid)', false),
    ('public.mark_order_arrived(uuid)', false),
    ('public.mark_order_ready(uuid)', false),
    ('public.pos_attach_slip(uuid, uuid)', false),
    ('public.pos_attach_slip(uuid, uuid, text)', false),
    ('public.pos_can_upload_slip(text)', false),
    ('public.pos_cancel_qr_sale(uuid, uuid, text, boolean)', false),
    ('public.pos_close_shift(uuid, numeric)', false),
    ('public.pos_collect_order(uuid, uuid, numeric)', false),
    ('public.pos_confirm_qr_sale(uuid, uuid, boolean)', false),
    ('public.pos_create_sale(uuid, uuid, jsonb, jsonb, numeric, numeric)', false),
    ('public.pos_create_sale(uuid, uuid, jsonb, jsonb, numeric, numeric, text)', false),
    ('public.pos_create_sale_329(uuid, uuid, jsonb, jsonb, numeric, numeric, text, text)', false),
    ('public.pos_finance_reconciliation(date, date)', false),
    ('public.pos_list_pickup_orders()', false),
    ('public.pos_open_shift(numeric)', false),
    ('public.pos_pending_qr_sales(uuid)', false),
    ('public.pos_print_receipts(uuid)', false),
    ('public.prepare_accepted_payment(uuid, text)', true),
    ('public.prepare_cod_payment(uuid, text)', true),
    ('public.produce_inventory_lot_328(uuid, numeric, text, date)', false),
    ('public.produce_inventory_recipe(uuid, numeric)', false),
    ('public.publish_pos_display(uuid, jsonb)', false),
    ('public.quote_promotion(text, text, numeric, integer, numeric, text)', true),
    ('public.quote_promotion_cart_329(text, text, numeric, integer, numeric, text, jsonb)', true),
    ('public.read_active_promotions(text)', true),
    ('public.read_customer_catalog_326()', true),
    ('public.read_customer_signage()', true),
    ('public.read_delivery_zone_quote(double precision, double precision)', true),
    ('public.read_order_slip_mode(uuid, text)', true),
    ('public.read_payment_channels()', true),
    ('public.read_pos_display(uuid)', true),
    ('public.read_shop_features()', true),
    ('public.record_staff_login(uuid)', false),
    ('public.register_delivery_proof(uuid, text, text, double precision, double precision)', false),
    ('public.register_staff_account(uuid, text, text, jsonb, uuid)', false),
    ('public.reject_customer_order(uuid, text)', false),
    ('public.remove_staff_account(uuid, text)', false),
    ('public.require_staff_password_change(uuid, uuid)', false),
    ('public.retry_cod_payment(uuid, text)', true),
    ('public.review_order_payment(uuid, boolean)', false),
    ('public.save_inventory_conversion_328(text, uuid, text, numeric)', false),
    ('public.save_inventory_recipe_302(uuid, jsonb)', false),
    ('public.save_inventory_usage_rule(uuid, text, numeric, uuid, bigint, bigint, uuid, uuid, boolean)', false),
    ('public.save_shop_features(jsonb, jsonb)', false),
    ('public.send_customer_chat_message(uuid, text, text)', true),
    ('public.send_staff_chat_image(uuid, text, text)', false),
    ('public.send_staff_chat_message(uuid, text)', false),
    ('public.set_delivery_proof_required(boolean)', false),
    ('public.set_inventory_rule_active(uuid, boolean)', false),
    ('public.shop_finance_daily(date, date)', false),
    ('public.shop_finance_report_327(date, date)', false),
    ('public.shop_finance_summary(date, date)', false),
    ('public.shop_order_profit(date, date)', false),
    ('public.shop_order_profit_326(date, date)', false),
    ('public.staff_username_available(text)', false),
    ('public.start_order_delivery(uuid)', false),
    ('public.start_paid_order(uuid)', false),
    ('public.submit_delivery_review(uuid, text, integer, text)', true),
    ('public.submit_order_review(uuid, text, integer, text)', true),
    ('public.submit_verified_order_review(uuid, text, integer, integer, text)', true),
    ('public.track_customer_order_326(uuid, text)', true),
    ('public.track_order(uuid, text)', true),
    ('public.update_bowl_note(uuid, text)', false),
    ('public.update_driver_status(uuid, text)', false),
    ('public.update_inventory_lot_328(uuid, text, date)', false),
    ('public.update_order_notes(uuid, text, text)', false),
    ('public.update_staff_account(uuid, text, text, jsonb, boolean)', false)
  ) as expected(signature, customer) loop
    select * into strict fn from pg_catalog.pg_proc where oid=item.signature::regprocedure;
    if not fn.prosecdef or fn.proowner<>current_user::regrole
       or fn.provolatile not in ('v','s') or fn.proisstrict or fn.provariadic<>0
       or fn.prokind<>'f' or fn.proparallel<>'u' or fn.proleakproof
       or fn.proconfig is distinct from array['search_path=""']
       or not has_function_privilege('authenticated',fn.oid,'execute')
       or not has_function_privilege('service_role',fn.oid,'execute')
       or has_function_privilege('anon',fn.oid,'execute') is distinct from item.customer
    then raise exception 'Unexpected RPC metadata for %',item.signature; end if;

    inner_id := replace(item.signature,'public.','shop_internal.');
    body := regexp_replace(pg_get_functiondef(fn.oid),
      '^CREATE OR REPLACE FUNCTION public[.]','CREATE FUNCTION shop_internal.');
    if left(body,length('CREATE FUNCTION shop_internal.')) <> 'CREATE FUNCTION shop_internal.'
    then raise exception 'Unexpected routine header %',item.signature; end if;
    execute body;
    execute format('revoke all on function %s from public,anon,authenticated,service_role',inner_id);
    execute format('grant execute on function %s to authenticated,service_role',inner_id);
    if item.customer then
      execute format('grant execute on function %s to anon',inner_id);
    end if;

    select coalesce(string_agg('$'||i,', ' order by i),'') into call_args
      from generate_series(1,fn.pronargs) i;
    wrapper := format(
      'create or replace function public.%I(%s) returns %s language sql security invoker %s set search_path = '''' begin atomic select %sshop_internal.%I(%s); end',
      fn.proname,pg_get_function_arguments(fn.oid),pg_get_function_result(fn.oid),
      case fn.provolatile when 's' then 'stable' else 'volatile' end,
      case when fn.proretset then '* from ' else '' end,fn.proname,call_args);
    execute wrapper;
    if not exists (select from pg_proc p join pg_proc implementation on implementation.oid=inner_id::regprocedure
      where p.oid=fn.oid and not p.prosecdef and p.prosqlbody is not null
        and p.proacl is not distinct from fn.proacl and p.proconfig=fn.proconfig
        and p.proargnames is not distinct from fn.proargnames
        and p.pronargdefaults=fn.pronargdefaults and p.proretset=fn.proretset
        and p.provolatile=fn.provolatile and implementation.prosrc=fn.prosrc and implementation.prosecdef)
      then raise exception 'RPC contract changed for %',item.signature; end if;
    count_done := count_done+1;
  end loop;
  if count_done<>96 then raise exception 'Incomplete RPC inventory'; end if;
end
$isolate$;

-- Explicit restrictive policies prevent future permissive policies from
-- exposing these backend-only tables. Existing table privileges stay revoked.
do $internal$
declare t text;
begin
  foreach t in array array['order_request_limits','order_v5_requests',
    'pos_display_sessions','pos_qr_sales','staff_login_limits','staff_session_revocations'] loop
    execute format('create policy block_browser_access on public.%I as restrictive for all to anon, authenticated using (false) with check (false)',t);
  end loop;
end
$internal$;
notify pgrst, 'reload schema';
