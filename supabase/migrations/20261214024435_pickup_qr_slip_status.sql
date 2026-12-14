-- POS pickup needs the order's immutable slip rule and a presence flag.
-- Preserve the existing permission check, checkout filters, search path and ACLs.
-- Do not send the storage path or add any payment or storage privilege.
do $patch$
declare
  f regprocedure := 'shop_internal.pos_list_pickup_orders()'::regprocedure;
  source text := pg_get_functiondef(f);
  anchor text := 'o.acceptance_required,o.promptpay_snapshot,o.created_at,';
begin
  if (select md5(replace(prosrc,chr(13),'')) from pg_proc where oid=f)
        is distinct from 'a62d5ca81d3d591ba155577f10e76be5'
     or cardinality(string_to_array(source,anchor)) <> 2 then
    raise exception 'Review pickup function before applying slip status';
  end if;
  execute replace(source,anchor,anchor ||
    'o.slip_mode_snapshot,(nullif(o.slip_url,'''') is not null) as has_slip,');
end $patch$;
