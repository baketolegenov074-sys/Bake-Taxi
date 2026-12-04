-- Passenger-safe discovery of online drivers and order-scoped driver contact details.
-- Driver clients publish their own location through taxi_update_driver_presence_location.

create or replace function public.taxi_update_driver_presence_location(
  p_is_online boolean,
  p_driver_lat double precision,
  p_driver_lon double precision,
  p_driver_bearing double precision
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  if p_is_online is null then
    raise exception 'Не указан статус водителя';
  end if;
  if p_is_online and (
    p_driver_lat is null or p_driver_lat not between -90 and 90
    or p_driver_lon is null or p_driver_lon not between -180 and 180
    or (p_driver_bearing is not null and p_driver_bearing not between 0 and 360)
  ) then
    raise exception 'Некорректные координаты водителя' using errcode = '22023';
  end if;
  update public.taxi_drivers
     set is_online = p_is_online,
         location_lat = case when p_is_online then p_driver_lat else null end,
         location_lon = case when p_is_online then p_driver_lon else null end,
         location_bearing = case when p_is_online then p_driver_bearing else null end,
         location_updated_at = case when p_is_online then now() else null end,
         updated_at = now()
   where user_id = v_user_id and approval_status = 'approved';
  if not found then
    raise exception 'Профиль одобренного водителя не найден' using errcode = '42501';
  end if;
end;
$$;

create or replace function public.taxi_get_online_drivers(
  p_lat double precision,
  p_lon double precision,
  p_radius_m integer default 12000
)
returns table (
  driver_name text,
  vehicle_make text,
  vehicle_color text,
  vehicle_plate text,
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
  select d.driver_name, d.vehicle_make, d.vehicle_color, d.vehicle_plate,
         d.location_lat, d.location_lon, d.location_bearing, d.location_updated_at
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

create or replace function public.taxi_get_order_driver_details(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_details jsonb;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'driver_name', d.driver_name,
    'driver_phone', d.driver_phone,
    'vehicle_make', d.vehicle_make,
    'vehicle_color', d.vehicle_color,
    'vehicle_plate', d.vehicle_plate
  )
  into v_details
  from public.taxi_orders o
  join public.taxi_drivers d on d.user_id = o.driver_id
  where o.id = p_order_id
    and o.passenger_id = v_user_id
    and o.status in ('accepted', 'driverArriving', 'inProgress');
  if not found then
    raise exception 'Водитель не назначен или заказ недоступен' using errcode = '42501';
  end if;
  return v_details;
end;
$$;

revoke all on function public.taxi_update_driver_presence_location(boolean,double precision,double precision,double precision) from public, anon;
revoke all on function public.taxi_get_online_drivers(double precision,double precision,integer) from public, anon;
revoke all on function public.taxi_get_order_driver_details(uuid) from public, anon;
grant execute on function public.taxi_update_driver_presence_location(boolean,double precision,double precision,double precision) to authenticated;
grant execute on function public.taxi_get_online_drivers(double precision,double precision,integer) to authenticated;
grant execute on function public.taxi_get_order_driver_details(uuid) to authenticated;