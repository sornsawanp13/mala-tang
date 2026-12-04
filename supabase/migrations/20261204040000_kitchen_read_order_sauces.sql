-- Order readers need the sauce lines of the same orders for kitchen preparation.
create policy kitchen_read_order_sauces on public.order_sauces
for select to authenticated
using (
  (select public.has_permission('view_orders'))
  and exists (select 1 from public.orders o where o.id=order_sauces.order_id)
);
