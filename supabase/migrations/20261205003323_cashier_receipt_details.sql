-- Print only sale snapshots. Cashiers may reprint their own receipts.
create function public.pos_print_receipts(p_order uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc), '[]'::jsonb)
  from (
    select r.order_id,r.cashier_name,r.method,r.amount,r.received,r.change_amount,r.created_at,
      jsonb_build_object(
        'order_number',o.order_number,'total_amount',o.total_amount,
        'subtotal_amount',o.subtotal_amount,'discount_amount',o.discount_amount,
        'promotion_code',o.promotion_code,'promotion_applications_329',o.promotion_applications_329,
        'delivery_fee_amount',o.delivery_fee_amount,
        'order_items',(select jsonb_agg(jsonb_build_object('ingredient_name',i.ingredient_name,
          'weight_grams',i.weight_grams,'price',i.price,'bowl_id',i.bowl_id) order by i.id)
          from public.order_items i where i.order_id=o.id),
        'order_bowls',(select jsonb_agg(jsonb_build_object('id',b.id,'bowl_number',b.bowl_number,
          'soup_name',b.soup_name,'spice_level',b.spice_level,'bowl_note',b.bowl_note,
          'cooking_method',b.cooking_method) order by b.bowl_number)
          from public.order_bowls b where b.order_id=o.id),
        'order_sauces',(select jsonb_agg(jsonb_build_object('bowl_id',s.bowl_id,'sauce_type',s.sauce_type,
          'sauce_name',s.sauce_name,'ingredients',s.ingredients,'price',s.price) order by s.cup_number)
          from public.order_sauces s where s.order_id=o.id),
        'order_product_items',(select jsonb_agg(jsonb_build_object('product_name',p.product_name,
          'quantity',p.quantity,'unit_price',p.unit_price,'note',p.note) order by p.id)
          from public.order_product_items p where p.order_id=o.id)
      ) as orders
    from public.pos_receipts r join public.orders o on o.id=r.order_id
    where (p_order is null or r.order_id=p_order) and ((select public.is_admin()) or
      (r.cashier_id=(select auth.uid()) and (select public.has_permission('collect_pos_payments'))))
    order by r.created_at desc,r.order_id limit 100
  ) r
$$;
revoke all on function public.pos_print_receipts(uuid) from public,anon;
grant execute on function public.pos_print_receipts(uuid) to authenticated;
