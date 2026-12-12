-- All shop writes are authenticated or performed by the Edge backend.
-- Keep RLS and authenticated catalog editing. Orders and staff use guarded RPCs.
do $$
declare
  target regclass;
begin
  for target in
    select oid::regclass from pg_class
    where relnamespace='public'::regnamespace and relkind='r' and relrowsecurity
  loop
    execute format('revoke references, trigger on table %s from authenticated, anon',target);
    if not exists (
      select from pg_policy where polrelid=target and polcmd<>'r'
        and (0=any(polroles) or 'anon'::regrole=any(polroles))
    ) then
      execute format('revoke insert, update, delete on table %s from anon',target);
    end if;
  end loop;
end $$;
revoke insert,update,delete on public.admin_users,public.orders,public.order_items,
  public.order_bowls,public.order_product_items,public.order_sauces from authenticated;
