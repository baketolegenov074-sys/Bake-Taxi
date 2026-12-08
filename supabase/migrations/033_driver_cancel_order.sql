-- Driver cancellation/reset for an order assigned to the current anonymous-auth driver.
-- SECURITY DEFINER is required to perform the controlled reset despite taxi_orders RLS.
-- Ownership is checked against auth.uid(); execution is limited to authenticated sessions.

create or replace function public.taxi_driver_cancel_order(p_order_id uuid)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
  v_old_status text;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  select *
    into v_order
    from public.taxi_orders
   where id = p_order_id
   for update;

  if not found then
    raise exception 'Заказ не найден' using errcode = 'P0002';
  end if;

  if v_order.driver_id is distinct from v_user_id then
    raise exception 'Заказ не назначен этому водителю' using errcode = '42501';
  end if;

  v_old_status := v_order.status;
  if v_old_status not in ('accepted', 'driverArriving', 'arrived') then
    raise exception 'Этот заказ уже нельзя вернуть в поиск' using errcode = '42501';
  end if;

  update public.taxi_orders
     set status = 'searching',
         driver_id = null,
         driver_lat = null,
         driver_lon = null,
         driver_bearing = null,
         driver_location_updated_at = null,
         arrived_at = null,
         updated_at = now()
   where id = p_order_id
     and driver_id = v_user_id
   returning * into v_order;

  if not found then
    raise exception 'Заказ уже изменён другим действием' using errcode = '40001';
  end if;

  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
  values (p_order_id, v_user_id, 'driver_cancelled', v_old_status, 'searching');

  return v_order;
end;
$function$;

revoke all on function public.taxi_driver_cancel_order(uuid) from public, anon;
grant execute on function public.taxi_driver_cancel_order(uuid) to authenticated;
