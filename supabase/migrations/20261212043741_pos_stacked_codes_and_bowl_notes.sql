-- Keep the existing checkout functions and their ACLs. Lock all requested
-- coupons in a consistent order before calculating the final sale.
do $patch$
declare
  fn regprocedure;
  body text;
  original text;
begin
  for fn in select oid::regprocedure from pg_proc where pronamespace='public'::regnamespace
    and proname in ('create_multi_bowl_order','insert_customer_order_326','pos_create_sale_329')
  loop
    original:=replace(pg_get_functiondef(fn),chr(13),'');
    body:=original;
    if (select proname from pg_proc where oid=fn)='pos_create_sale_329' then
      body:=replace(body,
        $old$PERFORM 1 FROM public.promotions WHERE upper(code)=upper(btrim(p_promotion_code)) FOR UPDATE;$old$,
        $new$PERFORM 1 FROM public.promotions
      WHERE upper(code) IN (
        SELECT upper(btrim(c)) FROM unnest(string_to_array(p_promotion_code,',')) requested(c)
        WHERE btrim(c)<>''
      )
      ORDER BY id FOR UPDATE;$new$);
    else
      body:=replace(body,'bowl_number, cooking_method,
      soup_name, spice_level, total_weight, total_amount',
                         'bowl_number, cooking_method,
      soup_name, spice_level, total_weight, total_amount, bowl_note');
      body:=replace(body,$old$(v_calc_bowl ->> 'total_amount')::numeric
    );$old$,$new$(v_calc_bowl ->> 'total_amount')::numeric,
      nullif(btrim(v_bowl->>'bowl_note'),'')
    );$new$);
      body:=replace(body,'INSERT INTO public.order_bowls (',$new$IF length(v_bowl->>'bowl_note')>500 THEN
      RAISE EXCEPTION 'Note too long';
    END IF;
    INSERT INTO public.order_bowls ($new$);
    end if;
    if body=original then raise exception 'Unexpected checkout definition %',fn;end if;
    execute body;
  end loop;
end $patch$;
