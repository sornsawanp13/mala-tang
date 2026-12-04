-- Use the same order, cashier, open shift and slip-mode checks as pos_attach_slip.
ALTER POLICY mala_payment_slips_pos_insert ON storage.objects
  TO authenticated
  WITH CHECK (bucket_id = 'payment-slips' AND public.pos_can_upload_slip(name));
