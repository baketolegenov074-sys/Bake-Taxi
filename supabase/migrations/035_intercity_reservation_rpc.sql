-- Migration 035: separate intercity reservation from active city dispatch.
alter table public.taxi_orders
  drop constraint if exists taxi_orders_status_check;

alter table public.taxi_orders
  add constraint taxi_orders_status_check
  check (status = any (array[
    'searching','reserved','accepted','driverArriving','arrived',
    'inProgress','completed','cancelled'
  ]));

create or replace function public.taxi_driver_reserve_intercity_order(p_order_id uuid)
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
     or v_order.status <> 'searching' or v_order.driver_id is not null then
    raise exception 'Межгород недоступен для бронирования' using errcode = '23505';
  end if;

  if v_order.exclusive_driver_id is not null
     and v_order.exclusive_until > pg_catalog.now()
     and v_order.exclusive_driver_id <> v_driver then
    raise exception 'Заказ временно предложен VIP-водителю первой очереди' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.taxi_drivers d
     where d.user_id = v_driver
       and d.approval_status = 'approved'
       and d.is_online
       and coalesce(d.is_blocked, false) = false
       and 'intercity' = any(d.services)
  ) then
    raise exception 'Водитель не одобрен, не на линии или межгород не подключён'
      using errcode = '42501';
  end if;

  if exists (
    select 1 from public.taxi_orders o
     where o.driver_id = v_driver
       and o.status in ('accepted','driverArriving','arrived','inProgress')
  ) then
    raise exception 'Сначала завершите активную поездку' using errcode = '23505';
  end if;

  update public.taxi_orders
     set driver_id = v_driver,
         status = 'reserved',
         exclusive_driver_id = null,
         exclusive_until = null,
         updated_at = pg_catalog.now()
   where id = p_order_id
     and status = 'searching'
     and driver_id is null
   returning * into v_order;

  if not found then
    raise exception 'Заказ уже забронирован или недоступен' using errcode = '23505';
  end if;

  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
  values (v_order.id, v_driver, 'intercity_reserved', 'searching', 'reserved');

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

  if not exists (
    select 1 from public.taxi_drivers d
     where d.user_id = v_driver
       and d.approval_status = 'approved'
       and coalesce(d.is_blocked, false) = false
       and 'intercity' = any(d.services)
  ) then
    raise exception 'Водитель не одобрен или межгород не подключён'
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

revoke all on function public.taxi_driver_reserve_intercity_order(uuid) from public, anon;
revoke all on function public.taxi_driver_start_intercity_order(uuid) from public, anon;
grant execute on function public.taxi_driver_reserve_intercity_order(uuid) to authenticated;
grant execute on function public.taxi_driver_start_intercity_order(uuid) to authenticated;
