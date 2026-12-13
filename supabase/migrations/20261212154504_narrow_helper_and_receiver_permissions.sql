-- Trigger execution does not need a direct browser grant on its function.
-- Keep policy checks for authenticated users, internal order routines for service_role.
do $$
declare fn regprocedure;
begin
  for fn in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace
    and (prorettype='trigger'::regtype or proname='staff_session_allowed') loop
    execute format('revoke execute on function %s from public,anon,authenticated',fn);
  end loop;
  for fn in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace
    and proname in ('can_access_delivery_order','can_manage_staff','can_upload_delivery_proof',
      'has_delivery_proof','has_permission','is_admin','is_staff_account_ready','pos_can_upload_slip') loop
    execute format('revoke execute on function %s from public,anon',fn);
    if not has_function_privilege('authenticated',fn,'execute') then raise exception 'Policy helper unavailable %',fn; end if;
  end loop;
end $$;

-- The payment panel uses payment_configuration. The legacy receiver remains
-- available to order triggers and the backend, never via the public settings row.
revoke select on public.shop_settings from authenticated;
grant select (id,shop_name,logo_url,delivery_fee,price_per_100g,
  dry_spice_enabled,dry_spice_levels,require_delivery_gps,require_delivery_proof,
  require_order_acceptance,chat_enabled,chat_after_close_hours,reviews_enabled,
  promotions_enabled,promotion_stacking_enabled,product_image_mode,
  print_settings,store_theme,opening_hours,updated_at) on public.shop_settings to authenticated;
