-- Send the current sale prices in the already-refreshed catalog, never stock counts.
do $$
declare
  definition text:=pg_get_functiondef('public.read_customer_catalog_326()'::regprocedure);
  needle text:=$old$'weighted_sales', s.weighted_sales,$old$;
  replacement text:=$new$'weighted_sales', s.weighted_sales,
    'weight_prices', case when s.weighted_sales then coalesce((
      select jsonb_object_agg(i.id::text, i.price_per_100g)
      from public.ingredients i where i.is_available
    ), '{}'::jsonb) else '{}'::jsonb end,$new$;
begin
  if position(needle in definition)=0 or position('''image_url'', p.image_url' in definition)=0 then
    raise exception 'Unexpected catalog version';
  end if;
  definition:=replace(definition,needle,replacement);
  execute replace(definition,'''image_url'', p.image_url','''image_url'', case when s.show_images then p.image_url end');
end $$;
