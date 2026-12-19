-- Match a local retry to a confirmed bill in this cashier's own open shift.
do $patch$
declare
  f text := pg_get_functiondef('shop_internal.pos_pending_qr_sales(uuid)'::regprocedure);
  marker text := $m$'order_id',o.id,'order_number',o.order_number$m$;
  expanded text := $m$'order_id',o.id,'order_number',o.order_number,'checkout_key',o.idempotency_key$m$;
begin
  if strpos(f,expanded)>0 then return; end if;
  if strpos(f,marker)=0 or strpos(f,'q.cashier_id=auth.uid()')=0 or strpos(f,'q.shift_id=p_shift')=0 then
    raise exception 'Unexpected POS pending list definition';
  end if;
  execute replace(f,marker,expanded);
end $patch$;
