-- Driver confirms the sender agreement by storing the agreed pickup time.
-- A parcel reservation cannot start navigation until that time has arrived.
begin;

create or replace function public.taxi_driver_set_parcel_schedule(
  p_order_id uuid,
  p_scheduled_at timestamptz
)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_driver uuid := auth.uid();
  v_order public.taxi_orders%rowtype;
begin
  if v_driver is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  if p_scheduled_at is null or p_scheduled_at <= pg_catalog.now() then
    raise exception 'Укажите будущее согласованное время забора посылки'
      using errcode = '22023';
  end if;

  select o.* into v_order
    from public.taxi_orders o
   where o.id = p_order_id
   for update;

  if not found
     or v_order.service <> 'intercity'
     or v_order.booking_mode is distinct from 'parcel'
     or v_order.driver_id is distinct from v_driver
     or v_order.status <> 'reserved' then
    raise exception 'Можно указать время только для закреплённой за вами посылки'
      using errcode = '42501';
  end if;

  update public.taxi_orders
     set scheduled_at = p_scheduled_at,
         updated_at = pg_catalog.now()
   where id = p_order_id
     and driver_id = v_driver
     and status = 'reserved'
  returning * into v_order;

  if not found then
    raise exception 'Не удалось сохранить согласованное время'
      using errcode = '23505';
  end if;

  return v_order;
end;
$$;

create or replace function public.taxi_driver_start_intercity_order(p_order_id uuid)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_driver uuid := auth.uid();
  v_order public.taxi_orders%rowtype;
begin
  if v_driver is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  select o.* into v_order
    from public.taxi_orders o
   where o.id = p_order_id
   for update;

  if not found or v_order.service <> 'intercity'
     or v_order.driver_id <> v_driver or v_order.status <> 'reserved' then
    raise exception 'Нет вашей забронированной поездки для запуска' using errcode = '42501';
  end if;

  if v_order.booking_mode = 'parcel' then
    if v_order.scheduled_at is null then
      raise exception 'Сначала согласуйте время забора с отправителем'
        using errcode = '22023';
    end if;
    if v_order.scheduled_at > pg_catalog.now() then
      raise exception 'Время забора посылки ещё не наступило'
        using errcode = '22023';
    end if;
  end if;

  -- Preserve the existing driver and vehicle-approval safeguards.
  if not exists (
    select 1 from public.taxi_drivers d
     where d.user_id = v_driver
       and d.approval_status = 'approved'
       and d.verification_status = 'approved'
       and not coalesce(d.is_blocked, false)
       and not exists (
         select 1 from public.taxi_driver_vehicle_applications a
          where a.driver_id = d.user_id and a.status = 'pending'
       )
  ) then
    raise exception 'Водитель не одобрен или ожидает одобрения автомобиля'
      using errcode = '42501';
  end if;

  if exists (
    select 1 from public.taxi_orders o
     where o.driver_id = v_driver
       and o.id <> p_order_id
       and o.status in ('accepted','driverArriving','arrived','inProgress')
  ) then
    raise exception 'Сначала завершите активную поездку' using errcode = '23505';
  end if;

  update public.taxi_orders
     set status = 'accepted',
         updated_at = pg_catalog.now()
   where id = p_order_id and driver_id = v_driver and status = 'reserved'
   returning * into v_order;

  if not found then
    raise exception 'Не удалось запустить забронированную поездку' using errcode = '23505';
  end if;

  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
  values (v_order.id, v_driver, 'intercity_started', 'reserved', 'accepted');

  return v_order;
end;
$$;

revoke all on function public.taxi_driver_set_parcel_schedule(uuid, timestamptz) from public, anon;
revoke all on function public.taxi_driver_start_intercity_order(uuid) from public, anon;
grant execute on function public.taxi_driver_set_parcel_schedule(uuid, timestamptz) to authenticated;
grant execute on function public.taxi_driver_start_intercity_order(uuid) to authenticated;

commit;
