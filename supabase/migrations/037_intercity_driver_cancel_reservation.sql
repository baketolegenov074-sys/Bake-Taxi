-- Return an unstarted intercity reservation and every carpool booking to the public feed.
-- Passenger order rows and seat quantities are preserved; only driver assignment/grouping is reset.

create or replace function public.taxi_driver_cancel_intercity_reservation(p_order_id uuid)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_driver uuid := auth.uid();
  v_order public.taxi_orders%rowtype;
  v_group_id uuid;
  v_blocked integer;
begin
  if v_driver is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;

  select o.* into v_order
    from public.taxi_orders o
   where o.id = p_order_id
   for update;

  if not found
     or v_order.service <> 'intercity'
     or v_order.driver_id is distinct from v_driver
     or v_order.status <> 'reserved' then
    raise exception 'Можно отменить только забронированный и ещё не начатый межгород' using errcode = '42501';
  end if;

  v_group_id := coalesce(v_order.carpool_group_id, v_order.id);

  perform 1
    from public.taxi_orders o
   where (o.id = v_group_id or o.carpool_group_id = v_group_id)
     and o.driver_id = v_driver
     and o.service = 'intercity'
   for update;

  select count(*)::integer into v_blocked
    from public.taxi_orders o
   where (o.id = v_group_id or o.carpool_group_id = v_group_id)
     and o.driver_id = v_driver
     and o.service = 'intercity'
     and o.status not in ('reserved', 'cancelled', 'completed');

  if v_blocked > 0 then
    raise exception 'В группе уже есть начатая поездка; возврат в ленту запрещён' using errcode = '42501';
  end if;

  with released as (
    update public.taxi_orders o
       set status = 'searching',
           driver_id = null,
           carpool_group_id = null,
           driver_lat = null,
           driver_lon = null,
           driver_bearing = null,
           driver_location_updated_at = null,
           arrived_at = null,
           updated_at = pg_catalog.now()
     where (o.id = v_group_id or o.carpool_group_id = v_group_id)
       and o.driver_id = v_driver
       and o.service = 'intercity'
       and o.status = 'reserved'
    returning o.id
  )
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
  select released.id, v_driver, 'intercity_reservation_cancelled', 'reserved', 'searching'
    from released;

  select o.* into v_order
    from public.taxi_orders o
   where o.id = p_order_id;

  return v_order;
end;
$function$;

revoke all on function public.taxi_driver_cancel_intercity_reservation(uuid) from public, anon;
grant execute on function public.taxi_driver_cancel_intercity_reservation(uuid) to authenticated;
