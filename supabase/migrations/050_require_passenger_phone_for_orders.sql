-- Require a saved Kazakhstan phone number before any passenger order is created.
-- Phone is manually entered; no SMS/WhatsApp verification is required.
create or replace function public.taxi_prepare_order_insert()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_vip_driver uuid;
begin
  if v_uid is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.taxi_passengers p
    where p.user_id = v_uid
      and p.phone ~ '^\+7[0-9]{10}$'
  ) then
    raise exception 'Сначала сохраните номер телефона в профиле пассажира'
      using errcode = '23514';
  end if;

  new.passenger_id := v_uid;
  new.driver_id := null;
  new.status := 'searching';
  new.price_kzt := coalesce(new.price_kzt, 250);
  new.boost_count := 0;
  new.created_at := now();
  new.updated_at := now();
  new.exclusive_driver_id := null;
  new.exclusive_until := null;

  select d.user_id into v_vip_driver
  from public.taxi_drivers d
  where d.vip_priority = true
    and d.approval_status = 'approved'
    and d.is_online = true
    and coalesce(d.is_blocked,false) = false
    and new.service = any(d.services)
    and d.location_lat is not null and d.location_lon is not null
    and d.location_updated_at >= now() - interval '90 seconds'
    and not exists (
      select 1 from public.taxi_orders active
      where active.driver_id=d.user_id
        and active.status in ('accepted','driverArriving','arrived','inProgress')
    )
    and 2 * 6371000 * asin(sqrt(
      power(sin(radians(d.location_lat - (new.pickup->>'latitude')::double precision)/2),2)
      + cos(radians((new.pickup->>'latitude')::double precision))
      * cos(radians(d.location_lat))
      * power(sin(radians(d.location_lon - (new.pickup->>'longitude')::double precision)/2),2)
    )) <= 15000
  order by 2 * 6371000 * asin(sqrt(
      power(sin(radians(d.location_lat - (new.pickup->>'latitude')::double precision)/2),2)
      + cos(radians((new.pickup->>'latitude')::double precision))
      * cos(radians(d.location_lat))
      * power(sin(radians(d.location_lon - (new.pickup->>'longitude')::double precision)/2),2)
    )) asc
  limit 1;

  if v_vip_driver is not null then
    new.exclusive_driver_id := v_vip_driver;
    new.exclusive_until := now() + interval '10 seconds';
  end if;
  return new;
end;
$function$;
