create or replace function public.read_pos_display(p_id uuid)
returns jsonb language sql security definer set search_path to ''
as $function$
  select case when cfg.display_qr and exists (select 1 from public.payment_configuration p where p.id=1 and p.qr_enabled) then session.payload else session.payload - 'qr' end
  from public.pos_display_sessions session
  join public.sales_configuration cfg on cfg.id=1 and cfg.pos_enabled and cfg.customer_display
  where session.id=p_id and session.updated_at > now()-interval '10 seconds';
$function$;
