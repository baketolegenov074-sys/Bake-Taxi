-- Migration 034: group intercity carpool orders (up to four seats).
alter table public.taxi_orders
  add column if not exists carpool_group_id uuid null;

create index if not exists taxi_orders_carpool_group_id_idx
  on public.taxi_orders (carpool_group_id)
  where carpool_group_id is not null;

create or replace function public.taxi_assign_intercity_carpool()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_candidate public.taxi_orders%rowtype;
  v_group_id uuid;
  v_used_seats integer;
begin
  if new.booking_mode <> 'seats'
     or new.from_city is null or new.to_city is null
     or new.status <> 'searching' or new.driver_id is not null then
    return new;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    lower(btrim(new.from_city)) || '|' || lower(btrim(new.to_city)), 34034));

  select c.* into v_candidate
    from public.taxi_orders c
   where c.id <> new.id
     and c.booking_mode = 'seats'
     and c.driver_id is not null
     and c.status in ('accepted','driverArriving','arrived','inProgress')
     and lower(btrim(c.from_city)) = lower(btrim(new.from_city))
     and lower(btrim(c.to_city)) = lower(btrim(new.to_city))
     and c.created_at >= now() - interval '1 hour'
     and abs(extract(epoch from (
       coalesce(c.scheduled_at,c.created_at) -
       coalesce(new.scheduled_at,new.created_at)))) <= 3600
   order by c.created_at
   limit 1
   for update;

  if not found then return new; end if;

  v_group_id := coalesce(v_candidate.carpool_group_id,v_candidate.id);

  select coalesce(sum(o.seats_count),0)::integer into v_used_seats
    from public.taxi_orders o
   where (o.carpool_group_id = v_group_id or o.id = v_group_id)
     and o.status not in ('cancelled','completed');

  if v_used_seats + greatest(coalesce(new.seats_count,1),1) > 4 then
    return new;
  end if;

  update public.taxi_orders
     set carpool_group_id = v_group_id, updated_at = now()
   where (id = v_candidate.id or carpool_group_id = v_group_id)
     and driver_id = v_candidate.driver_id
     and status in ('accepted','driverArriving','arrived','inProgress');

  update public.taxi_orders
     set driver_id = v_candidate.driver_id,
         carpool_group_id = v_group_id,
         status = 'accepted',
         updated_at = now()
   where id = new.id;
  return new;
end;
$$;

drop trigger if exists taxi_auto_assign_intercity_carpool on public.taxi_orders;
create trigger taxi_auto_assign_intercity_carpool
after insert on public.taxi_orders
for each row execute function public.taxi_assign_intercity_carpool();

create or replace function public.taxi_driver_join_intercity_carpool(p_order_id uuid)
returns public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_driver uuid := auth.uid();
  v_active public.taxi_orders%rowtype;
  v_target public.taxi_orders%rowtype;
  v_group uuid;
  v_used integer;
begin
  if v_driver is null then
    raise exception 'Требуется авторизация' using errcode='42501';
  end if;

  select o.* into v_active from public.taxi_orders o
   where o.driver_id=v_driver and o.booking_mode='seats'
     and o.status in ('accepted','driverArriving','arrived','inProgress')
     and o.created_at >= now()-interval '1 hour'
   order by o.created_at limit 1 for update;
  if not found then
    raise exception 'Нет активного рейса «С попутчиками»' using errcode='P0002';
  end if;

  select o.* into v_target from public.taxi_orders o
   where o.id=p_order_id for update;
  if not found then
    raise exception 'Заказ попутчика не найден' using errcode='P0002';
  end if;

  if v_target.booking_mode <> 'seats' or v_target.status <> 'searching'
     or v_target.driver_id is not null
     or lower(btrim(v_target.from_city)) <> lower(btrim(v_active.from_city))
     or lower(btrim(v_target.to_city)) <> lower(btrim(v_active.to_city))
     or abs(extract(epoch from (
       coalesce(v_target.scheduled_at,v_target.created_at) -
       coalesce(v_active.scheduled_at,v_active.created_at)))) > 3600 then
    raise exception 'Заказ не подходит для присоединения к этому рейсу' using errcode='22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    lower(btrim(v_active.from_city)) || '|' || lower(btrim(v_active.to_city)),34034));

  v_group := coalesce(v_active.carpool_group_id,v_active.id);
  select coalesce(sum(o.seats_count),0)::integer into v_used
    from public.taxi_orders o
   where (o.carpool_group_id=v_group or o.id=v_group)
     and o.status not in ('cancelled','completed');
  if v_used + greatest(coalesce(v_target.seats_count,1),1) > 4 then
    raise exception 'В рейсе нет свободных мест (максимум 4)' using errcode='22023';
  end if;

  update public.taxi_orders set carpool_group_id=v_group, updated_at=now()
   where (id=v_active.id or carpool_group_id=v_group)
     and driver_id=v_driver
     and status in ('accepted','driverArriving','arrived','inProgress');

  update public.taxi_orders set driver_id=v_driver, carpool_group_id=v_group,
       status='accepted', updated_at=now()
   where id=p_order_id returning * into v_target;
  return v_target;
end;
$$;

create or replace function public.taxi_intercity_carpool_passengers(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_group uuid;
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Требуется авторизация' using errcode='42501';
  end if;

  select coalesce(o.carpool_group_id,o.id) into v_group
    from public.taxi_orders o
   where o.id=p_order_id and o.booking_mode='seats';
  if not found then
    raise exception 'Заказ попутчика не найден' using errcode='P0002';
  end if;

  if not exists (
    select 1 from public.taxi_orders m
     where (m.carpool_group_id=v_group or m.id=v_group)
       and (m.passenger_id=v_uid or m.driver_id=v_uid)
  ) then
    raise exception 'Нет доступа к данным этой группы' using errcode='42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'order_id',o.id,'passenger_id',o.passenger_id,
    'name',o.passenger_name,'phone',o.passenger_phone,
    'seats_count',o.seats_count,
    'pickup_address',coalesce(o.pickup->>'address',o.pickup->>'name'),
    'dropoff_address',coalesce(o.destination->>'address',o.destination->>'name'),
    'comment',o.note,'price_kzt',o.price_kzt,'status',o.status
  ) order by o.created_at),'[]'::jsonb)
  into v_result
  from public.taxi_orders o
  where (o.carpool_group_id=v_group or o.id=v_group)
    and o.status not in ('cancelled','completed');
  return v_result;
end;
$$;

revoke all on function public.taxi_assign_intercity_carpool() from public,anon,authenticated;
revoke all on function public.taxi_driver_join_intercity_carpool(uuid) from public,anon;
revoke all on function public.taxi_intercity_carpool_passengers(uuid) from public,anon;
grant execute on function public.taxi_driver_join_intercity_carpool(uuid) to authenticated;
grant execute on function public.taxi_intercity_carpool_passengers(uuid) to authenticated;
