-- Staff web clients authenticate before using these operations. Keep all
-- function-level role checks and explicit service grants, including overloads.
do $$
declare
  routine regprocedure;
begin
  for routine in
    select oid::regprocedure from pg_proc
    where pronamespace='public'::regnamespace and proname in (
      'accept_customer_order','assign_delivery_staff','complete_driver_order',
      'confirm_cash_payment','driver_confirm_cash_payment','driver_prepare_qr_payment',
      'register_delivery_proof','update_driver_status','review_order_payment',
      'set_delivery_proof_required','list_staff_accounts','remove_staff_account',
      'update_staff_account','manage_order_review','list_staff_chat_messages',
      'send_staff_chat_message','send_staff_chat_image','change_inventory_stock',
      'change_stock_328','create_inventory_resource','inventory_history_328',
      'inventory_low_stock','link_recipe_catalog_328','produce_inventory_lot_328',
      'produce_inventory_recipe','receive_inventory_stock','save_inventory_conversion_328',
      'save_inventory_recipe_302','save_inventory_usage_rule','set_inventory_rule_active',
      'update_inventory_lot_328','shop_finance_daily','shop_finance_report_327',
      'shop_finance_summary','shop_order_profit','shop_order_profit_326',
      'pos_create_sale','pos_attach_slip','pos_cancel_qr_sale','pos_close_shift',
      'pos_collect_order','pos_confirm_qr_sale','pos_list_pickup_orders','pos_open_shift',
      'pos_pending_qr_sales','publish_pos_display','pos_create_sale_329',
      'pos_checkout_contact','pos_print_receipts','pos_finance_reconciliation'
    )
  loop
    execute format('revoke execute on function %s from public, anon',routine);
    if has_function_privilege('anon',routine,'execute')
      or not has_function_privilege('authenticated',routine,'execute')
      or not has_function_privilege('service_role',routine,'execute') then
      raise exception 'Unexpected permissions on %',routine;
    end if;
  end loop;
end $$;
