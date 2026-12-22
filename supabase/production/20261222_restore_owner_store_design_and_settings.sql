-- Restore the fields used by StoreSettingsPanel and StoreDesigner.
-- Existing owner-only RLS remains required. Do not grant payment fields.
do $$
begin
  if not (select relrowsecurity from pg_class where oid='public.shop_settings'::regclass)
     or not exists (select 1 from pg_policies where schemaname='public' and tablename='shop_settings'
       and cmd in ('ALL','UPDATE') and permissive='PERMISSIVE' and qual='is_admin()' and with_check='is_admin()')
     or exists (select 1 from pg_policies where schemaname='public' and tablename='shop_settings'
       and cmd in ('ALL','UPDATE') and permissive='PERMISSIVE' and (qual is distinct from 'is_admin()' or with_check is distinct from 'is_admin()'))
  then raise exception 'Review shop settings policies first'; end if;
end $$;
grant update(shop_name,logo_url,store_theme,opening_hours,print_settings,price_per_100g,delivery_fee,require_delivery_proof,chat_after_close_hours,chat_enabled,reviews_enabled,promotions_enabled,promotion_stacking_enabled) on public.shop_settings to authenticated;
update storage.buckets set allowed_mime_types=array['image/jpeg','image/png','image/webp'],file_size_limit=5000000
where id='product-images' and allowed_mime_types=array['image/jpeg'] and file_size_limit=2097152;
notify pgrst, 'reload schema';