drop function if exists public.taxi_get_online_drivers(double precision,double precision,integer);

create function public.taxi_get_online_drivers(
  p_lat double precision,
  p_lon double precision,
  p_radius_m integer default 12000
)
returns table (
  location_lat double precision,
  location_lon double precision,
  location_bearing double precision,
  location_updated_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select d.location_lat, d.location_lon, d.location_bearing, d.location_updated_at
    from public.taxi_drivers d
   where p_lat between -90 and 90
     and p_lon between -180 and 180
     and p_radius_m between 250 and 20000
     and d.approval_status = 'approved'
     and d.is_online = true
     and d.location_lat is not null
     and d.location_lon is not null
     and d.location_updated_at >= now() - interval '90 seconds'
     and abs(d.location_lat - p_lat) <= p_radius_m::double precision / 111320.0
     and abs(d.location_lon - p_lon) <= p_radius_m::double precision /
         greatest(111320.0 * abs(cos(radians(p_lat))), 1000.0)
     and (
       111320.0 * sqrt(
         power(d.location_lat - p_lat, 2) +
         power((d.location_lon - p_lon) * cos(radians(p_lat)), 2)
       )
     ) <= p_radius_m
   order by
     111320.0 * sqrt(
       power(d.location_lat - p_lat, 2) +
       power((d.location_lon - p_lon) * cos(radians(p_lat)), 2)
     )
   limit 150;
$$;

revoke all on function public.taxi_get_online_drivers(double precision,double precision,integer) from public, anon;
grant execute on function public.taxi_get_online_drivers(double precision,double precision,integer) to authenticated;