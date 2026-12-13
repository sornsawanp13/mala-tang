-- Expected Data API grants in the isolated test project. Check every overload,
-- including internal and trigger functions. This is a grant test, not a write test.
begin;
create temp table expected(name text, arity integer, audience text, primary key(name,arity));
insert into expected values
  ('accept_customer_order',1,'authenticated'),
  ('assign_delivery_staff',2,'authenticated'),
  ('calculate_bowl_food_total',1,'customer'),
  ('calculate_bowl_sauce_total',1,'customer'),
  ('calculate_custom_sauce_total',1,'customer'),
  ('calculate_multi_bowl_food_total',1,'customer'),
  ('calculate_multi_bowl_total',1,'customer'),
  ('calculate_recipe_sauce_total',1,'customer'),
  ('can_access_delivery_order',1,'authenticated'),
  ('can_manage_staff',0,'authenticated'),
  ('can_upload_delivery_proof',1,'authenticated'),
  ('cancel_customer_order',3,'customer'),
  ('change_inventory_stock',6,'authenticated'),
  ('change_stock_328',10,'authenticated'),
  ('check_order_rate_limit',1,'internal'),
  ('check_staff_login_limit',1,'internal'),
  ('complete_driver_order',1,'authenticated'),
  ('complete_paid_order',1,'authenticated'),
  ('confirm_cash_payment',1,'authenticated'),
  ('confirm_cod_payment',1,'authenticated'),
  ('create_customer_order_326',1,'internal'),
  ('create_inventory_resource',3,'authenticated'),
  ('create_multi_bowl_order',1,'internal'),
  ('create_multi_bowl_order_with_upload_token',1,'internal'),
  ('create_order_v5',1,'internal'),
  ('create_order_with_sauces',1,'internal'),
  ('create_order_with_upload_token',1,'internal'),
  ('delivery_zone_fee',2,'internal'),
  ('driver_confirm_cash_payment',1,'authenticated'),
  ('driver_prepare_qr_payment',1,'authenticated'),
  ('finalize_payment_slip',3,'internal'),
  ('finish_staff_password_change',1,'internal'),
  ('generate_multi_bowl_order_number',0,'internal'),
  ('get_my_staff_account',0,'authenticated'),
  ('get_sauce_cup_price',2,'customer'),
  ('has_delivery_proof',1,'authenticated'),
  ('has_permission',1,'authenticated'),
  ('insert_customer_order_326',1,'internal'),
  ('inventory_history_328',4,'authenticated'),
  ('inventory_low_stock',0,'authenticated'),
  ('is_admin',0,'authenticated'),
  ('is_staff_account_ready',0,'authenticated'),
  ('issue_order_upload_token',1,'internal'),
  ('link_recipe_catalog_328',2,'authenticated'),
  ('list_customer_chat_messages',2,'customer'),
  ('list_public_order_reviews',0,'customer'),
  ('list_staff_accounts',0,'authenticated'),
  ('list_staff_chat_messages',1,'authenticated'),
  ('manage_order_review',3,'authenticated'),
  ('mark_cod_order_ready',1,'authenticated'),
  ('mark_order_arrived',1,'authenticated'),
  ('mark_order_ready',1,'authenticated'),
  ('order_cost_mappings_complete_327',1,'internal'),
  ('pos_attach_slip',2,'authenticated'),
  ('pos_attach_slip',3,'authenticated'),
  ('pos_can_upload_slip',1,'authenticated'),
  ('pos_cancel_qr_sale',4,'authenticated'),
  ('pos_checkout_contact',10,'authenticated'),
  ('pos_close_shift',2,'authenticated'),
  ('pos_collect_order',3,'authenticated'),
  ('pos_confirm_qr_sale',3,'authenticated'),
  ('pos_create_sale',6,'authenticated'),
  ('pos_create_sale',7,'authenticated'),
  ('pos_create_sale_329',8,'authenticated'),
  ('pos_finance_reconciliation',2,'authenticated'),
  ('pos_list_pickup_orders',0,'authenticated'),
  ('pos_open_shift',1,'authenticated'),
  ('pos_pending_qr_sales',1,'authenticated'),
  ('pos_print_receipts',1,'authenticated'),
  ('prepare_accepted_payment',2,'customer'),
  ('prepare_cod_payment',2,'customer'),
  ('produce_inventory_lot_328',4,'authenticated'),
  ('produce_inventory_recipe',2,'authenticated'),
  ('publish_pos_display',2,'authenticated'),
  ('quote_promotion',6,'customer'),
  ('quote_promotion_cart_329',7,'customer'),
  ('quote_promotion_single_329',7,'internal'),
  ('read_active_promotions',1,'customer'),
  ('read_customer_catalog_326',0,'customer'),
  ('read_customer_signage',0,'customer'),
  ('read_delivery_zone_quote',2,'customer'),
  ('read_order_slip_mode',2,'customer'),
  ('read_payment_channels',0,'customer'),
  ('read_pos_display',1,'customer'),
  ('read_shop_features',0,'customer'),
  ('receive_inventory_stock',5,'authenticated'),
  ('record_staff_login',1,'authenticated'),
  ('register_delivery_proof',5,'authenticated'),
  ('register_staff_account',5,'authenticated'),
  ('reject_customer_order',2,'authenticated'),
  ('remove_staff_account',2,'authenticated'),
  ('reorder_catalog_categories',1,'authenticated'),
  ('require_staff_password_change',2,'authenticated'),
  ('resolve_staff_login',1,'internal'),
  ('retry_cod_payment',2,'customer'),
  ('review_order_payment',2,'authenticated'),
  ('save_inventory_conversion_328',4,'authenticated'),
  ('save_inventory_recipe_302',2,'authenticated'),
  ('save_inventory_usage_rule',9,'authenticated'),
  ('save_shop_features',2,'authenticated'),
  ('send_customer_chat_image',4,'internal'),
  ('send_customer_chat_message',3,'customer'),
  ('send_staff_chat_image',3,'authenticated'),
  ('send_staff_chat_message',2,'authenticated'),
  ('set_delivery_proof_required',1,'authenticated'),
  ('set_inventory_rule_active',2,'authenticated'),
  ('shop_finance_daily',2,'authenticated'),
  ('shop_finance_report_327',2,'authenticated'),
  ('shop_finance_summary',2,'authenticated'),
  ('shop_hours_allow_checkout',2,'internal'),
  ('shop_order_profit',2,'authenticated'),
  ('shop_order_profit_326',2,'authenticated'),
  ('staff_session_allowed',2,'internal'),
  ('staff_username_available',1,'authenticated'),
  ('start_order_delivery',1,'authenticated'),
  ('start_paid_order',1,'authenticated'),
  ('submit_delivery_review',4,'customer'),
  ('submit_order_review',4,'customer'),
  ('submit_verified_order_review',5,'customer'),
  ('track_customer_order_326',2,'customer'),
  ('track_order',2,'customer'),
  ('update_bowl_note',2,'authenticated'),
  ('update_driver_status',2,'authenticated'),
  ('update_inventory_lot_328',3,'authenticated'),
  ('update_order_notes',3,'authenticated'),
  ('update_staff_account',5,'authenticated'),
  ('valid_sauce_cup_prices',2,'customer'),
  ('valid_staff_permissions',1,'customer'),
  ('valid_staff_username',1,'customer'),
  ('validate_bowl_soup',2,'customer'),
  ('validate_bowl_spice',3,'customer'),
  ('validate_checkout_contact',3,'internal'),
  ('validate_customer_details',1,'customer'),
  ('validate_multi_bowl_payload',1,'customer'),
  ('validate_order_request_key',1,'customer'),
  ('verify_order_upload_token',2,'internal'),
  ('visible_inventory_328',0,'authenticated');
create temp view actual as
select p.proname::text name, p.pronargs::int arity,p.prorettype='trigger'::regtype as is_trigger,
  has_function_privilege('anon',p.oid,'execute') a,
  has_function_privilege('authenticated',p.oid,'execute') u,
  p.prosecdef d, coalesce(array_to_string(p.proconfig,',') like '%search_path=%',false) pinned
from pg_proc p where p.pronamespace='public'::regnamespace;
do $$
begin
 if exists(select from actual where (is_trigger and (a or u)) or (d and not pinned))
   then raise exception 'Unexpected trigger access or search path';end if;
 if exists(select from (select * from actual where not is_trigger) x full join expected e using(name,arity)
   where x.name is null or e.name is null or a is distinct from (audience='customer')
     or u is distinct from (audience<>'internal'))
   then raise exception 'Routine grant drift'; end if;
 if exists(select from pg_tables where schemaname='public' and not rowsecurity)
    or not (select relrowsecurity from pg_class where oid='storage.objects'::regclass)
    or exists(select from storage.buckets where id in ('chat-images','payment-slips','delivery-proofs') and public)
    then raise exception 'Unexpected visibility';end if;
 if exists(select 1 from pg_class t where t.relnamespace='public'::regnamespace and t.relkind='r'
    and (has_table_privilege('anon',t.oid,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES')
      or has_table_privilege('authenticated',t.oid,'TRUNCATE,TRIGGER,REFERENCES')
      or (t.relname in ('orders','order_items','order_product_items','order_bowls','order_sauces','admin_users')
         and has_table_privilege('authenticated',t.oid,'INSERT,UPDATE,DELETE'))))
    then raise exception 'Unexpected write grant';end if;
 if exists(select from pg_policies p where schemaname='public' and cmd<>'SELECT' and permissive='PERMISSIVE'
   and (coalesce(qual,'')||coalesce(with_check,'')) not like '%is_admin()%'
   and not (tablename='orders' and cmd='UPDATE' and not has_table_privilege('authenticated','public.orders','UPDATE'))
   and not (tablename='staff_view_preferences' and qual like '%user_id = auth.uid()%' and with_check like '%is_staff_account_ready()%'))
   then raise exception 'Review additional write paths';end if;
 if exists(select from unnest(array['anon','authenticated']) as roles(rol) where
   has_column_privilege(rol,'public.shop_settings','promptpay_id','SELECT') or
   has_column_privilege(rol,'public.shop_settings','promptpay_qr_url','SELECT') or
   has_column_privilege(rol,'public.inventory_resources','cost_per_base_unit','SELECT'))
   then raise exception 'Sensitive column readable'; end if;
end $$;
select count(*) signatures, count(*) filter(where is_trigger) triggers,
  count(*) filter(where d) definers,count(*) filter(where a) customer,
  count(*) filter(where u and not a) authenticated_only,
  (select count(*) from pg_policies where schemaname='public') public_policies,
  (select count(*) from pg_policies where schemaname='storage') storage_policies from actual;
rollback;
