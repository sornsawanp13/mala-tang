-- mala-tang-test. Each new checkout captures the shop's acceptance rule once.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='owner@example.com'),true);
do $$
declare
  enabled boolean;
  product uuid;
  stock numeric;
  payload jsonb;
  response jsonb;
  bill uuid;
  first_id uuid;
  auto_id uuid;
begin
  select id,stock_quantity into strict product,stock from public.products where name='QA TEST ONLY — น้ำเปล่า';
  foreach enabled in array array[true,false,true] loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('require_order_acceptance',enabled));
    payload:=jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),
      'payment_method','cash','order_service','takeaway','customer_name','QA switch','customer_phone','0800000000',
      'bowls','[]'::jsonb,'products',jsonb_build_array(jsonb_build_object('product_id',product,'quantity',1)));
    response:=public.create_customer_order_326(payload);
    if (response->>'waiting_for_acceptance')::boolean is distinct from enabled then raise exception 'Wrong status';end if;
    bill:=(response->>'order_id')::uuid;
    set constraints check_new_order_features immediate;
    set constraints check_new_order_features deferred;
    if not exists(select from public.orders where id=bill and acceptance_required=enabled and total_amount=15) then
      raise exception 'Acceptance snapshot %',enabled;
    end if;
    if first_id is null then first_id:=bill; end if;
    if not enabled then auto_id:=bill; end if;
  end loop;
  if not exists(select from public.orders where id=first_id and acceptance_required and accepted_at is null)
    or not exists(select from public.orders where id=auto_id and not acceptance_required)
    or (select stock_quantity from public.products where id=product) is distinct from stock-3 then
    raise exception 'Order snapshot or stock drift';
  end if;
  if public.confirm_cash_payment(auto_id) is not true then raise exception 'Original automatic checkout blocked'; end if;
  update public.shop_settings set promptpay_id='0000000000' where id=1;
  update public.payment_configuration set promptpay_target='0000000000' where id=1;
  foreach enabled in array array[false,true] loop
    perform public.save_shop_features(public.read_shop_features(),jsonb_build_object('require_order_acceptance',enabled));
    payload:=payload||jsonb_build_object('idempotency_key',gen_random_uuid(),'request_token',encode(extensions.gen_random_bytes(32),'hex'),'payment_method','promptpay');
    response:=public.create_customer_order_326(payload);
    bill:=(response->>'order_id')::uuid;
    if enabled then
      begin
        perform public.prepare_accepted_payment(bill,payload->>'request_token');
        raise exception 'Early QR';
      exception when raise_exception then if sqlerrm<>'Payment unavailable' then raise; end if; end;
      perform public.accept_customer_order(bill);
    end if;
    if (public.prepare_accepted_payment(bill,payload->>'request_token')->>'total_amount')::numeric is distinct from 15 then raise exception 'QR unavailable';end if;
  end loop;
end $$;
select 'three cash snapshots, stock and both QR acceptance modes verified' result;
rollback;
