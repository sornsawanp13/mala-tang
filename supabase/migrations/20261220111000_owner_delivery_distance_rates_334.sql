-- Distance bands are opt-in. Keep polygon rules intact for switching back.
create table public.delivery_distance_rates (
 id smallint primary key check(id=1),
 enabled boolean not null default false,
 latitude double precision check(latitude between -90 and 90),
 longitude double precision check(longitude between -180 and 180),
 bands jsonb not null default '[]' check(jsonb_typeof(bands)='array'),
 revision bigint not null default 0,
 check(not enabled or (latitude is not null and longitude is not null and jsonb_array_length(bands)>0))
);
alter table public.delivery_distance_rates enable row level security;
revoke all on public.delivery_distance_rates from public,anon,authenticated;
grant select,update(enabled,latitude,longitude,bands) on public.delivery_distance_rates to authenticated;
create policy owner_read_rates on public.delivery_distance_rates for select to authenticated using ((select public.is_admin()));
create policy owner_update_rates on public.delivery_distance_rates for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
insert into public.delivery_distance_rates(id) values(1);
create function shop_internal.validate_delivery_distance_rates() returns trigger
language plpgsql set search_path='' as $$
declare b jsonb; last_km numeric:=0; km numeric; cost numeric;
begin
 for b in select value from jsonb_array_elements(new.bands) loop
   if jsonb_typeof(b->'km') is distinct from 'number' or jsonb_typeof(b->'fee') is distinct from 'number' then raise exception 'ระบุระยะทางและค่าจัดส่งให้ครบ'; end if;
   km:=(b->>'km')::numeric; cost:=(b->>'fee')::numeric;
   if km<=last_km or km>20016 or km<>round(km,3) or cost<0 or cost>100000 or cost<>round(cost,2) then raise exception 'ตรวจระยะทางเรียงจากน้อยไปมากและค่าจัดส่ง';end if;
   last_km:=km;
 end loop;
 new.revision:=old.revision+1;
 return new;
end $$;
revoke all on function shop_internal.validate_delivery_distance_rates() from public,anon,authenticated;
create trigger validate_delivery_rates before update on public.delivery_distance_rates for each row execute function shop_internal.validate_delivery_distance_rates();

CREATE OR REPLACE FUNCTION shop_internal.read_delivery_zone_quote(p_latitude double precision, p_longitude double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.sales_configuration%rowtype; fee numeric; r public.delivery_distance_rates%rowtype; km double precision;
begin
 if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then raise exception 'พิกัด GPS ไม่ถูกต้อง';end if;
 select * into strict s from public.sales_configuration where id=1;
 if not s.delivery_enabled then return jsonb_build_object('serviceable',false,'zone_configured',false);end if;
 if s.zone_limits then
   select * into strict r from public.delivery_distance_rates where id=1;
   if r.enabled then
     km:=12742.0*asin(sqrt(least(1.0,
       sin(radians(p_latitude-r.latitude)/2)^2+
       cos(radians(r.latitude))*cos(radians(p_latitude))*sin(radians(p_longitude-r.longitude)/2)^2)));
     select (b->>'fee')::numeric into fee from jsonb_array_elements(r.bands) b
       where km <= (b->>'km')::double precision + 1e-9 order by (b->>'km')::numeric limit 1;
     return jsonb_build_object('serviceable',fee is not null,'zone_configured',true,
       'distance_km',round(km::numeric,3),'max_km',r.bands->-1->'km',
       'delivery_fee',case when s.charge_delivery then fee else 0 end);
   end if;
   fee:=public.delivery_zone_fee(p_latitude,p_longitude);
 else select delivery_fee into fee from public.shop_settings where id=1;end if;
 return jsonb_build_object('serviceable',fee is not null,'zone_configured',s.zone_limits,'delivery_fee',case when s.charge_delivery then fee else 0 end);
end $function$
;
