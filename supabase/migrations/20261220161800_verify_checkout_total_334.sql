-- Verify the displayed total only for new orders. Existing request keys return their saved order.
do $migration$
declare
  definition text := pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure);
  anchor text := 'WHERE id = (v_result->>''order_id'')::uuid RETURNING * INTO STRICT v_order;';
begin
  if position('expected_total' in definition)>0 then return; end if;
  if array_length(string_to_array(definition,anchor),1) is distinct from 2 then
    raise exception 'Unexpected checkout definition';
  end if;
  execute replace(definition,anchor,anchor||$check$
      if p_payload ? 'expected_total' then
        if jsonb_typeof(p_payload->'expected_total') is distinct from 'number'
           or (p_payload->'expected_total')::numeric is distinct from v_order.total_amount then
          raise exception using errcode='P0326', message='ยอดชำระเปลี่ยนแล้ว กรุณาตรวจสอบยอดใหม่ก่อนยืนยันอีกครั้ง';
        end if;
      end if;
$check$);
end
$migration$;