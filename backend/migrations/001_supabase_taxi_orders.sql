-- Bake Taxi order backend for the shared Supabase project.
-- Isolated taxi_* objects; does not modify BAKE Navigator tables.

create table if not exists public.taxi_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.taxi_drivers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  approval_status text not null default 'pending'
    check (approval_status in ('pending','approved','rejected')),
  services text[] not null default '{}'
    check (services <@ array['cityTaxi','intercity','parcel','freight','towTruck','mobileTire']::text[]),
  is_online boolean not null default false,
  updated_at timestamptz not null default now()
);

create table if not exists public.taxi_orders (
  id uuid primary key default gen_random_uuid(),
  passenger_id uuid not null references auth.users(id),
  driver_id uuid references auth.users(id),
  service text not null check (service in ('cityTaxi','intercity','parcel','freight','towTruck','mobileTire')),
  pickup jsonb not null check (jsonb_typeof(pickup) = 'object'
    and (pickup->>'latitude')::double precision between -90 and 90
    and (pickup->>'longitude')::double precision between -180 and 180),
  destination jsonb not null check (jsonb_typeof(destination) = 'object'
    and (destination->>'latitude')::double precision between -90 and 90
    and (destination->>'longitude')::double precision between -180 and 180),
  stops jsonb not null default '[]'::jsonb
    check (jsonb_typeof(stops) = 'array' and jsonb_array_length(stops) <= 1),
  vehicle_class text,
  note text check (note is null or char_length(note) <= 500),
  status text not null default 'searching'
    check (status in ('searching','accepted','driverArriving','inProgress','completed','cancelled')),
  price_kzt integer not null default 250 check (price_kzt between 250 and 10000000),
  boost_count integer not null default 0 check (boost_count >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint taxi_city_vehicle_required check (service <> 'cityTaxi' or nullif(trim(vehicle_class),'') is not null),
  constraint taxi_assistance_note_required check (
    service not in ('parcel','freight','towTruck','mobileTire') or nullif(trim(note),'') is not null
  ),
  constraint taxi_order_points_differ check (
    (pickup->>'latitude', pickup->>'longitude')
      is distinct from (destination->>'latitude', destination->>'longitude')
  )
);

create table if not exists public.taxi_order_events (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.taxi_orders(id) on delete cascade,
  actor_id uuid references auth.users(id),
  event_type text not null,
  old_status text,
  new_status text,
  created_at timestamptz not null default now()
);

create unique index if not exists taxi_orders_one_active_per_driver_idx
  on public.taxi_orders(driver_id)
  where driver_id is not null and status in ('accepted','driverArriving','inProgress');
create index if not exists taxi_orders_open_service_created_idx
  on public.taxi_orders(service, created_at desc) where status = 'searching';
create index if not exists taxi_orders_passenger_created_idx
  on public.taxi_orders(passenger_id, created_at desc);
create index if not exists taxi_orders_driver_status_idx
  on public.taxi_orders(driver_id, status) where driver_id is not null;
create index if not exists taxi_order_events_order_created_idx
  on public.taxi_order_events(order_id, created_at desc);

alter table public.taxi_admins enable row level security;
alter table public.taxi_drivers enable row level security;
alter table public.taxi_orders enable row level security;
alter table public.taxi_order_events enable row level security;

drop policy if exists taxi_admins_read_self on public.taxi_admins;
create policy taxi_admins_read_self on public.taxi_admins
  for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists taxi_drivers_read_own_or_admin on public.taxi_drivers;
create policy taxi_drivers_read_own_or_admin on public.taxi_drivers
  for select to authenticated using (
    user_id = (select auth.uid())
    or exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

drop policy if exists taxi_drivers_register_self on public.taxi_drivers;
create policy taxi_drivers_register_self on public.taxi_drivers
  for insert to authenticated with check (
    user_id = (select auth.uid()) and approval_status = 'pending' and is_online = false
  );

drop policy if exists taxi_drivers_update_self_pending on public.taxi_drivers;
create policy taxi_drivers_update_self_pending on public.taxi_drivers
  for update to authenticated using (
    user_id = (select auth.uid()) and approval_status = 'pending'
  ) with check (
    user_id = (select auth.uid()) and approval_status = 'pending' and is_online = false
  );

drop policy if exists taxi_drivers_update_approved_presence on public.taxi_drivers;
create policy taxi_drivers_update_approved_presence on public.taxi_drivers
  for update to authenticated using (
    user_id = (select auth.uid()) and approval_status = 'approved'
  ) with check (
    user_id = (select auth.uid()) and approval_status = 'approved'
  );

drop policy if exists taxi_drivers_admin_manage on public.taxi_drivers;
create policy taxi_drivers_admin_manage on public.taxi_drivers
  for all to authenticated using (
    exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  ) with check (
    exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

drop policy if exists taxi_orders_read_participants on public.taxi_orders;
create policy taxi_orders_read_participants on public.taxi_orders
  for select to authenticated using (
    passenger_id = (select auth.uid())
    or driver_id = (select auth.uid())
    or (status = 'searching' and exists (
      select 1 from public.taxi_drivers d
      where d.user_id = (select auth.uid())
        and d.approval_status = 'approved' and d.is_online
        and service = any(d.services)
    ))
    or exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

drop policy if exists taxi_orders_create_self on public.taxi_orders;
create policy taxi_orders_create_self on public.taxi_orders
  for insert to authenticated with check (
    passenger_id = (select auth.uid()) and driver_id is null and status = 'searching'
  );

drop policy if exists taxi_events_read_participant on public.taxi_order_events;
create policy taxi_events_read_participant on public.taxi_order_events
  for select to authenticated using (
    exists (select 1 from public.taxi_orders o
      where o.id = order_id and (o.passenger_id = (select auth.uid()) or o.driver_id = (select auth.uid())))
    or exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

grant select, insert on public.taxi_orders to authenticated;
grant select on public.taxi_admins, public.taxi_order_events to authenticated;
grant select, insert, update on public.taxi_drivers to authenticated;
grant usage, select on sequence public.taxi_order_events_id_seq to authenticated;

create or replace function public.taxi_prepare_order_insert()
returns trigger language plpgsql security invoker set search_path = ''
as $
begin
  if auth.uid() is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  new.passenger_id := auth.uid();
  new.driver_id := null;
  new.status := 'searching';
  new.price_kzt := 250;
  new.boost_count := 0;
  new.created_at := now();
  new.updated_at := now();
  return new;
end;
$;
revoke all on function public.taxi_prepare_order_insert() from public, anon, authenticated;
drop trigger if exists taxi_prepare_order_before_insert on public.taxi_orders;
create trigger taxi_prepare_order_before_insert before insert on public.taxi_orders
for each row execute function public.taxi_prepare_order_insert();

create or replace function public.taxi_accept_order(p_order_id uuid)
returns public.taxi_orders language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
begin
  if v_user_id is null then raise exception 'Требуется авторизация' using errcode = '42501'; end if;
  if not exists (
    select 1 from public.taxi_drivers d
    where d.user_id = v_user_id and d.approval_status = 'approved' and d.is_online
      and exists (select 1 from public.taxi_orders o
        where o.id = p_order_id and o.service = any(d.services))
  ) then raise exception 'Водитель не одобрен, не на линии или услуга не подходит' using errcode = '42501'; end if;
  if exists (select 1 from public.taxi_orders o
    where o.driver_id = v_user_id and o.status in ('accepted','driverArriving','inProgress')) then
    raise exception 'Сначала завершите текущий заказ' using errcode = '23505';
  end if;
  update public.taxi_orders set driver_id = v_user_id, status = 'accepted', updated_at = now()
    where id = p_order_id and status = 'searching' and driver_id is null returning * into v_order;
  if not found then raise exception 'Заказ уже принят или недоступен' using errcode = '23505'; end if;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (v_order.id, v_user_id, 'accepted', 'searching', 'accepted');
  return v_order;
end;
$$;

create or replace function public.taxi_update_order_status(p_order_id uuid, p_status text)
returns public.taxi_orders language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
  v_old_status text;
  v_is_admin boolean;
begin
  if v_user_id is null then raise exception 'Требуется авторизация' using errcode = '42501'; end if;
  select * into v_order from public.taxi_orders where id = p_order_id for update;
  if not found then raise exception 'Заказ не найден' using errcode = 'P0002'; end if;
  v_old_status := v_order.status;
  select exists(select 1 from public.taxi_admins a where a.user_id = v_user_id) into v_is_admin;
  if v_order.passenger_id = v_user_id then
    if p_status <> 'cancelled' or v_old_status not in ('searching','accepted','driverArriving') then
      raise exception 'Пассажир может отменить заказ только до начала поездки' using errcode = '42501';
    end if;
  elsif v_order.driver_id = v_user_id then
    if not ((v_old_status = 'accepted' and p_status in ('driverArriving','cancelled'))
      or (v_old_status = 'driverArriving' and p_status in ('inProgress','cancelled'))
      or (v_old_status = 'inProgress' and p_status = 'completed')) then
      raise exception 'Недопустимый переход статуса заказа' using errcode = '42501';
    end if;
  elsif not v_is_admin then
    raise exception 'Нет доступа к заказу' using errcode = '42501';
  end if;
  if p_status not in ('searching','accepted','driverArriving','inProgress','completed','cancelled') then
    raise exception 'Неизвестный статус заказа';
  end if;
  update public.taxi_orders set status = p_status, updated_at = now()
    where id = p_order_id returning * into v_order;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, v_user_id, 'status_changed', v_old_status, p_status);
  return v_order;
end;
$$;

revoke all on function public.taxi_accept_order(uuid) from public, anon;
revoke all on function public.taxi_update_order_status(uuid,text) from public, anon;
grant execute on function public.taxi_accept_order(uuid) to authenticated;
grant execute on function public.taxi_update_order_status(uuid,text) to authenticated;

create or replace function public.taxi_record_order_created()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.taxi_order_events(order_id, actor_id, event_type, new_status)
  values (new.id, new.passenger_id, 'created', new.status);
  return new;
end;
$$;
revoke all on function public.taxi_record_order_created() from public, anon, authenticated;
drop trigger if exists taxi_order_created_event on public.taxi_orders;
create trigger taxi_order_created_event after insert on public.taxi_orders
for each row execute function public.taxi_record_order_created();
