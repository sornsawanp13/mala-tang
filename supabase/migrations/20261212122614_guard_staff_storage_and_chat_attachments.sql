-- Keep chat rows behind list_staff_chat_messages. The previous Storage
-- subquery ran with owner-only message RLS, hiding attached images from staff.
create schema if not exists private;
create or replace function private.chat_file_attached(object_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.has_permission('manage_orders') and exists (
    select 1 from public.order_chat_messages where image_path=object_name
  );
$$;
revoke all on function private.chat_file_attached(text) from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.chat_file_attached(text) to authenticated;

alter policy mala_chat_images_staff_read on storage.objects using (
  bucket_id='chat-images' and (select public.has_permission('manage_orders'))
  and (select (public.read_shop_features()->>'chat_enabled')::boolean)
  and private.chat_file_attached(name)
);
alter policy mala_chat_images_staff_delete_orphan on storage.objects using (
  bucket_id='chat-images' and owner_id=(select auth.uid())::text
  and (select public.has_permission('manage_orders'))
  and not private.chat_file_attached(name)
);
alter policy step278_owner_chat on public.order_chat_messages using (
  (select public.is_admin()) and (select (public.read_shop_features()->>'chat_enabled')::boolean)
);

-- Apply the same account-readiness and delivery status checks as the RPCs.
create policy shop_private_file_reads on storage.objects as restrictive
for select to authenticated using (
  bucket_id not in ('delivery-proofs','payment-slips','chat-images')
  or (select public.is_staff_account_ready())
);
create policy shop_staff_file_writes on storage.objects as restrictive
for insert to authenticated with check (
  bucket_id not in ('customer-signage','product-images','delivery-proofs','payment-slips','chat-images')
  or ((select public.is_staff_account_ready()) and
    case when bucket_id='delivery-proofs' then
      case when split_part(name,'/',1) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           then public.can_upload_delivery_proof(split_part(name,'/',1)::uuid)
           else false end
    else true end)
);
