create or replace function public.confirm_cod_payment(p_order_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  -- Serialize collection with reassignment, cancellation and retries.
  perform 1 from public.orders where id = p_order_id for update;
  if not (public.is_admin() or public.can_access_delivery_order(p_order_id)) then
    raise exception 'Permission denied';
  end if;
  update public.orders set payment_status = 'paid'
   where id = p_order_id and payment_method = 'cod'
     and coalesce(cod_payment_type, 'cash') = 'cash' and payment_status = 'pending'
     and ((coalesce(fulfillment_type, 'pickup') = 'pickup' and order_status = 'ready')
       or (fulfillment_type = 'delivery' and order_status = 'arrived'));
  return found;
end;
$$;
