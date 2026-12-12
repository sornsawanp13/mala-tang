-- Read acceptance only from the shop when inserting a new online order.
-- Keep the caller's strict bowl validation and existing idempotency path.
do $patch$
declare
  change record;
  definition text;
begin
  for change in select * from (values
    ('public.insert_customer_order_326(jsonb)'::regprocedure,
     $old$p_payload->>'fulfillment_type', true$old$,
     $new$p_payload->>'fulfillment_type',
    coalesce((select require_order_acceptance from public.shop_settings where id=1 for share),true)$new$),
    ('public.create_customer_order_326(jsonb)'::regprocedure,
     $old$'waiting_for_acceptance', v_order.accepted_at IS NULL$old$,
     $new$'waiting_for_acceptance', v_order.acceptance_required AND v_order.accepted_at IS NULL$new$),
    ('public.prepare_accepted_payment(uuid,text)'::regprocedure,
     $old$AND acceptance_required = true
    AND accepted_at IS NOT NULL$old$,
     $new$AND (accepted_at IS NOT NULL OR (acceptance_required = false AND order_service IS DISTINCT FROM 'pos'))$new$)
  ) as patches(fn,previous,replacement) loop
    definition:=replace(pg_get_functiondef(change.fn),chr(13),'');
    if cardinality(string_to_array(definition,change.previous))<>2 then
      raise exception 'Unexpected definition of %',change.fn;
    end if;
    execute replace(definition,change.previous,change.replacement);
  end loop;
end $patch$;
