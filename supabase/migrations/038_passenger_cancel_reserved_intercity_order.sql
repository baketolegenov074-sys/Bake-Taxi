-- Allow a passenger to cancel their own accepted intercity reservation.
-- The passenger app already calls taxi_update_order_status; no app release is required.

create or replace function public.taxi_update_order_status(
  p_order_id uuid,
  p_status text
)
returns public.taxi_orders
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
  v_old_status text;
  v_is_admin boolean;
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

  v_old_status := v_order.status;

  select exists (
    select 1
      from public.taxi_admins a
     where a.user_id = v_user_id
  )
  into v_is_admin;

  if v_order.passenger_id = v_user_id then
    if p_status <> 'cancelled'
       or not (
         v_old_status in ('searching', 'accepted', 'driverArriving', 'arrived', 'inProgress')
         or (v_order.service = 'intercity' and v_old_status = 'reserved')
       ) then
      raise exception 'Пассажир может отменить только активный заказ' using errcode = '42501';
    end if;
  elsif v_order.driver_id = v_user_id then
    if not (
      (v_old_status = 'accepted' and p_status in ('arrived', 'cancelled'))
      or (v_old_status = 'driverArriving' and p_status in ('arrived', 'inProgress', 'cancelled'))
      or (v_old_status = 'arrived' and p_status in ('inProgress', 'cancelled'))
      or (v_old_status = 'inProgress' and p_status in ('completed', 'cancelled'))
    ) then
      raise exception 'Недопустимый переход статуса заказа' using errcode = '42501';
    end if;
  elsif not v_is_admin then
    raise exception 'Нет доступа к заказу' using errcode = '42501';
  end if;

  if p_status not in ('searching', 'accepted', 'driverArriving', 'arrived', 'inProgress', 'completed', 'cancelled') then
    raise exception 'Неизвестный статус заказа';
  end if;

  update public.taxi_orders
     set status = p_status,
         arrived_at = case
           when p_status = 'arrived' and v_old_status <> 'arrived' then now()
           when p_status <> 'arrived' then null
           else arrived_at
         end,
         updated_at = now()
   where id = p_order_id
   returning * into v_order;

  insert into public.taxi_order_events (
    order_id, actor_id, event_type, old_status, new_status
  )
  values (
    p_order_id, v_user_id, 'status_changed', v_old_status, p_status
  );

  return v_order;
end;
$function$;
