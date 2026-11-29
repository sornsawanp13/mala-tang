-- Minimal test-only storage setup for existing upload flows.
-- Buckets are empty at migration time. No objects or user data are deleted.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES
  ('product-images','product-images',true,5000000,ARRAY['image/jpeg','image/png','image/webp']),
  ('customer-signage','customer-signage',true,10485760,ARRAY['image/jpeg','image/png','image/webp','image/gif','video/mp4']),
  ('payment-slips','payment-slips',false,8000000,ARRAY['image/jpeg','image/png','image/webp']),
  ('delivery-proofs','delivery-proofs',false,5000000,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT (id) DO NOTHING;

CREATE POLICY mala_product_images_public_read ON storage.objects
FOR SELECT TO public USING (bucket_id='product-images');

CREATE POLICY mala_product_images_owner_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='product-images' AND EXISTS (
    SELECT 1 FROM public.admin_users a
    WHERE a.user_id=auth.uid() AND a.is_active AND a.role='owner'
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_customer_signage_public_read ON storage.objects
FOR SELECT TO public USING (bucket_id='customer-signage');

CREATE POLICY mala_customer_signage_owner_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='customer-signage' AND EXISTS (
    SELECT 1 FROM public.admin_users a
    WHERE a.user_id=auth.uid() AND a.is_active AND a.role='owner'
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_payment_slips_owner_read ON storage.objects
FOR SELECT TO authenticated USING (
  bucket_id='payment-slips' AND EXISTS (
    SELECT 1 FROM public.admin_users a
    WHERE a.user_id=auth.uid() AND a.is_active AND a.role='owner'
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_payment_slips_pos_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='payment-slips'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/pos/[0-9a-f-]{36}/[0-9a-f-]{36}\\.(jpg|png|webp)$'
  AND split_part(name,'/',3)=auth.uid()::text
  AND EXISTS (
    SELECT 1 FROM public.admin_users a
    WHERE a.user_id=auth.uid() AND a.is_active
      AND (a.role='owner' OR a.permissions @> '{"collect_pos_payments":true}'::jsonb)
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
  AND EXISTS (
    SELECT 1 FROM public.orders o
    WHERE o.id=split_part(name,'/',1)::uuid AND o.cancelled_at IS NULL
  )
);

CREATE POLICY mala_delivery_proofs_owner_read ON storage.objects
FOR SELECT TO authenticated USING (
  bucket_id='delivery-proofs'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/'
  AND EXISTS (
    SELECT 1 FROM public.orders o JOIN public.admin_users a ON a.user_id=auth.uid()
    WHERE o.id=split_part(name,'/',1)::uuid AND a.is_active AND a.role='owner'
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_delivery_proofs_assigned_driver_read ON storage.objects
FOR SELECT TO authenticated USING (
  bucket_id='delivery-proofs'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/'
  AND EXISTS (
    SELECT 1 FROM public.orders o JOIN public.admin_users a ON a.user_id=auth.uid()
    WHERE o.id=split_part(name,'/',1)::uuid AND o.delivery_staff_id=auth.uid()
      AND a.is_active AND a.permissions @> '{"deliver_orders":true}'::jsonb
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_delivery_proofs_owner_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='delivery-proofs'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/'
  AND EXISTS (
    SELECT 1 FROM public.orders o JOIN public.admin_users a ON a.user_id=auth.uid()
    WHERE o.id=split_part(name,'/',1)::uuid AND a.is_active AND a.role='owner'
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

CREATE POLICY mala_delivery_proofs_assigned_driver_insert ON storage.objects
FOR INSERT TO authenticated WITH CHECK (
  bucket_id='delivery-proofs'
  AND name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/'
  AND EXISTS (
    SELECT 1 FROM public.orders o JOIN public.admin_users a ON a.user_id=auth.uid()
    WHERE o.id=split_part(name,'/',1)::uuid AND o.delivery_staff_id=auth.uid()
      AND a.is_active AND a.permissions @> '{"deliver_orders":true}'::jsonb
      AND a.disabled_at IS NULL AND a.deleted_at IS NULL
  )
);

