-- Passenger can revise the destination and fare while the current order is active.
-- This migration is intentionally additive and keeps existing order submission unchanged.

create or replace function public.taxi_update_order_destination(
  p_order_id uuid,
  p_destination jsonb,
  p_price_kzt integer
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
  if jsonb_typeof(p_destination) <> 'object'
     or coalesce((p_destination->>'latitude')::double precision, 999) not between -90 and 90
     or coalesce((p_destination->>'longitude')::double precision, 999) not between -180 and 180 then
    raise exception 'Координаты назначения указаны неверно';
  end if;
  if p_price_kzt < 450 or p_price_kzt > 10000000 then
    raise exception 'Стоимость заказа вне допустимого диапазона';
  end if;

  select * into v_order
    from public.taxi_orders
    where id = p_order_id and passenger_id = v_user_id
    for update;
  if not found then
    raise exception 'Заказ не найден или нет доступа' using errcode = '42501';
  end if;
  if v_order.status not in ('searching','accepted','driverArriving','inProgress') then
    raise exception 'Изменение адреса недоступно для этого заказа';
  end if;
  if (p_destination->>'latitude', p_destination->>'longitude')
       is not distinct from
     (v_order.pickup->>'latitude', v_order.pickup->>'longitude') then
    raise exception 'Точки отправления и назначения совпадают';
  end if;

  update public.taxi_orders
     set destination = p_destination,
         price_kzt = p_price_kzt,
         updated_at = now()
   where id = p_order_id
   returning * into v_order;

  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, v_user_id, 'destination_changed', v_order.status, v_order.status);
  return v_order;
end;
$$;

create or replace function public.taxi_update_order_status(p_order_id uuid, p_status text)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
  v_old_status text;
  v_is_admin boolean;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  select * into v_order from public.taxi_orders where id = p_order_id for update;
  if not found then
    raise exception 'Заказ не найден' using errcode = 'P0002';
  end if;
  v_old_status := v_order.status;
  select exists(select 1 from public.taxi_admins a where a.user_id = v_user_id)
    into v_is_admin;

  if v_order.passenger_id = v_user_id then
    if p_status <> 'cancelled'
       or v_old_status not in ('searching','accepted','driverArriving','inProgress') then
      raise exception 'Пассажир может отменить только активный заказ' using errcode = '42501';
    end if;
  elsif v_order.driver_id = v_user_id then
    if not ((v_old_status = 'accepted' and p_status in ('driverArriving','cancelled'))
      or (v_old_status = 'driverArriving' and p_status in ('inProgress','cancelled'))
      or (v_old_status = 'inProgress' and p_status in ('completed','cancelled'))) then
      raise exception 'Недопустимый переход статуса заказа' using errcode = '42501';
    end if;
  elsif not v_is_admin then
    raise exception 'Нет доступа к заказу' using errcode = '42501';
  end if;

  if p_status not in ('searching','accepted','driverArriving','inProgress','completed','cancelled') then
    raise exception 'Неизвестный статус заказа';
  end if;
  update public.taxi_orders
     set status = p_status, updated_at = now()
   where id = p_order_id
   returning * into v_order;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, v_user_id, 'status_changed', v_old_status, p_status);
  return v_order;
end;
$$;

revoke all on function public.taxi_update_order_destination(uuid,jsonb,integer) from public, anon;
revoke all on function public.taxi_update_order_status(uuid,text) from public, anon;
grant execute on function public.taxi_update_order_destination(uuid,jsonb,integer) to authenticated;
grant execute on function public.taxi_update_order_status(uuid,text) to authenticated;
