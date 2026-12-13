-- No customer or anonymous policy reads cost ledgers. Customer checkout
-- uses guarded service routines and the public menu projection.
revoke select on public.inventory_resources,public.inventory_resource_movements,
  public.stock_movements,public.inventory_costs,public.order_cost_snapshots from anon;
