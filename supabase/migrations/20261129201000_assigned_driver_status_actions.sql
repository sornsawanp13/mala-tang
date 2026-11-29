-- Allow only the assigned driver (or the owner) to move a delivery through
-- the driver-facing states. Kitchen order permissions do not grant delivery
-- actions; the owner can still supervise all orders.
CREATE OR REPLACE FUNCTION public.start_order_delivery(p_order_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.can_access_delivery_order(p_order_id)) THEN
    RAISE EXCEPTION 'Permission denied';
  END IF;
  UPDATE public.orders
  SET order_status = 'delivering'
  WHERE id = p_order_id
    AND fulfillment_type = 'delivery'
    AND order_status = 'ready'
    AND (payment_status = 'paid' OR (payment_method = 'cod' AND payment_status = 'pending'));
  RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_order_arrived(p_order_id uuid)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NOT (public.is_admin() OR public.can_access_delivery_order(p_order_id)) THEN
    RAISE EXCEPTION 'Permission denied';
  END IF;
  UPDATE public.orders
  SET order_status = 'arrived'
  WHERE id = p_order_id
    AND fulfillment_type = 'delivery'
    AND order_status = 'delivering';
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.start_order_delivery(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_order_delivery(uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.mark_order_arrived(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_order_arrived(uuid) TO authenticated, service_role;
