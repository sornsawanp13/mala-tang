-- Preserve the existing folder/permission policy and access to previous messages.
create policy chat_image_feature_enabled on storage.objects as restrictive
for insert to authenticated
with check (bucket_id <> 'chat-images' or (select (public.read_shop_features()->>'chat_images')::boolean));
