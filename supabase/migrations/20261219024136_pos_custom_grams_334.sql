-- POS checkout sets the channel only after checking cashier permissions.
-- Keep the existing integer, per-item, order and amount limits.
do $patch$
declare
  original text := pg_get_functiondef('public.calculate_bowl_food_total(jsonb)'::regprocedure);
  old_check text := 'OR NOT (v_grams = ANY(v_food.weight_options))';
  new_check text := $check$OR (NOT coalesce(v_grams = ANY(v_food.weight_options),false)
           AND CASE WHEN current_setting('mala.promotion_channel',true) = 'pos'
                    THEN public.has_permission('collect_pos_payments') IS NOT TRUE
                    ELSE true END)$check$;
begin
  if strpos(original, new_check)>0 then return; end if;
  if strpos(original, old_check)=0 then raise exception 'Unexpected bowl weight validation'; end if;
  execute replace(original,old_check,new_check);
end $patch$;
