-- The REST gateway maps unrecognised SQLSTATEs to 500. Return a client
-- validation error for the rejected settings and stale shift requests.
do $$
declare
  f regprocedure;
  original text;
begin
  foreach f in array array['public.pos_open_shift(numeric)'::regprocedure,
                           'public.check_shop_payment_availability()'::regprocedure] loop
    original := pg_get_functiondef(f);
    if position('errcode=''P0332''' in original)=0 then
      raise exception 'Unexpected definition of %', f;
    end if;
    execute replace(original, 'errcode=''P0332''', 'errcode=''PT400''');
  end loop;
end;
$$;
