CREATE OR REPLACE FUNCTION public.confirm_cod_payment(p_order_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

  IF NOT COALESCE(public.is_admin(), false) THEN
    RAISE EXCEPTION 'Permission denied';
  END IF;

  UPDATE public.orders
  SET payment_status = 'paid'
  WHERE id = p_order_id
    AND payment_method = 'cod'
    AND COALESCE(cod_payment_type, 'cash') = 'cash'
    AND payment_status = 'pending'
    AND (
        (
          COALESCE(fulfillment_type, 'pickup') = 'pickup'
          AND order_status = 'ready'
        )
        OR
        (
          fulfillment_type = 'delivery'
          AND order_status = 'arrived'
        )
      );

  RETURN FOUND;

END;
$function$

