-- 031: store intercity departure time and expose assigned driver details
-- for every active passenger order state.
begin;

alter table public.taxi_orders
  add column if not exists scheduled_at timestamptz;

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
    'driver_name', coalesce(d.driver_name, u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name'),
    'driver_phone', coalesce(d.driver_phone, u.phone, u.raw_user_meta_data->>'phone'),
    'vehicle_make', coalesce(d.vehicle_make, u.raw_user_meta_data->>'vehicle_make'),
    'vehicle_color', coalesce(d.vehicle_color, u.raw_user_meta_data->>'vehicle_color'),
    'vehicle_plate', coalesce(d.vehicle_plate, u.raw_user_meta_data->>'vehicle_plate')
  )
  into v_details
  from public.taxi_orders o
  join public.taxi_drivers d on d.user_id = o.driver_id
  left join auth.users u on u.id = d.user_id
  where o.id = p_order_id
    and o.passenger_id = v_user_id
    and o.driver_id is not null
    and o.status in (
      'accepted', 'on_way', 'arrived', 'in_progress',
      'driverArriving', 'inProgress'
    );

  if not found then
    raise exception 'Водитель не назначен или заказ недоступен' using errcode = '42501';
  end if;
  return v_details;
end;
$$;

revoke all on function public.taxi_get_order_driver_details(uuid) from public, anon;
grant execute on function public.taxi_get_order_driver_details(uuid) to authenticated;

commit;
