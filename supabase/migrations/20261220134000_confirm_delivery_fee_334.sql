-- Require the quoted fee on new clients only. Successful retries use the original snapshot.
do $migration$
declare
  src text:=pg_get_functiondef('public.create_customer_order_326(jsonb)'::regprocedure);
  needle text:=$needle$v_delivery_fee:=(quote->>'delivery_fee')::numeric;$needle$;
begin
  if strpos(src,'expected_delivery_fee')>0 then return; end if;
  if array_length(string_to_array(src,needle),1)<>2 then raise exception 'Unexpected checkout definition'; end if;
  execute replace(src,needle,needle||$guard$
          if p_payload ? 'expected_delivery_fee' then
            if jsonb_typeof(p_payload->'expected_delivery_fee') is distinct from 'number'
               or (p_payload->'expected_delivery_fee')::numeric is distinct from v_delivery_fee then
              raise exception using errcode='P0326',message='ค่าจัดส่งเปลี่ยนแล้ว กรุณาตรวจสอบยอดใหม่ก่อนยืนยันอีกครั้ง';
            end if;
          end if;$guard$);
end $migration$;