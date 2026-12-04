-- Publish road-snapped driver coordinates on the assigned active taxi order.
alter table public.taxi_orders
  add column if not exists driver_lat double precision,
  add column if not exists driver_lon double precision,
  add column if not exists driver_bearing double precision,
  add column if not exists driver_location_updated_at timestamptz;

alter table public.taxi_orders
  drop constraint if exists taxi_orders_driver_location_valid,
  add constraint taxi_orders_driver_location_valid check (
    (driver_lat is null and driver_lon is null)
    or (
      driver_lat between -90 and 90
      and driver_lon between -180 and 180
    )
  );

create or replace function public.taxi_update_driver_location(
  p_order_id uuid,
  p_driver_lat double precision,
  p_driver_lon double precision,
  p_driver_bearing double precision
)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  if p_driver_lat is null or p_driver_lat not between -90 and 90
     or p_driver_lon is null or p_driver_lon not between -180 and 180
     or p_driver_bearing is null or p_driver_bearing not between 0 and 360 then
    raise exception 'Некорректные координаты водителя' using errcode = '22023';
  end if;

  update public.taxi_orders
     set driver_lat = p_driver_lat,
         driver_lon = p_driver_lon,
         driver_bearing = p_driver_bearing,
         driver_location_updated_at = now(),
         updated_at = now()
   where id = p_order_id
     and driver_id = v_user_id
     and status in ('accepted', 'driverArriving', 'inProgress')
   returning * into v_order;

  if not found then
    raise exception 'Активный заказ водителя не найден' using errcode = '42501';
  end if;

  return v_order;
end;
$$;

revoke all on function public.taxi_update_driver_location(uuid,double precision,double precision,double precision) from public, anon;
grant execute on function public.taxi_update_driver_location(uuid,double precision,double precision,double precision) to authenticated;
