-- Keep existing owner content. A newly bootstrapped shop needs its singleton.
insert into public.customer_signage(id) values (1) on conflict (id) do nothing;

alter policy signage_read on public.customer_signage
  to authenticated using (public.is_admin());

-- Customers need layout settings even while advertising is disabled.
create or replace function public.read_customer_signage()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select (s.settings - 'ads') || jsonb_build_object('ads',
    case when f.signage_ads then coalesce((
      select jsonb_agg(ad order by position)
      from jsonb_array_elements(
        case when jsonb_typeof(s.settings->'ads') = 'array'
             then s.settings->'ads' else '[]'::jsonb end
      ) with ordinality entries(ad, position)
      where ad->'active' = 'true'::jsonb
    ), '[]'::jsonb) else '[]'::jsonb end)
  from public.customer_signage s
  join public.sales_configuration f on f.id=s.id
  where s.id=1 and f.pos_enabled and f.customer_display;
$$;
revoke all on function public.read_customer_signage() from public;
grant execute on function public.read_customer_signage() to anon, authenticated;
