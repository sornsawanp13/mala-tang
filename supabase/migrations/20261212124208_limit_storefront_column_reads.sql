-- The customer UI selects menu fields explicitly. Keep stock and receiver
-- details out of anonymous table reads. QR details come from order snapshots.
revoke select on public.ingredients, public.shop_settings from anon;
grant select (id,name,category,category_id,uses_shop_price,price_per_100g,
  weight_options,is_available,image_url) on public.ingredients to anon;
grant select (id,shop_name,logo_url,delivery_fee,price_per_100g,
  dry_spice_enabled,dry_spice_levels,require_delivery_gps,require_delivery_proof,
  require_order_acceptance,chat_enabled,chat_after_close_hours,reviews_enabled,
  promotions_enabled,promotion_stacking_enabled,product_image_mode,
  print_settings,store_theme,opening_hours,updated_at) on public.shop_settings to anon;
