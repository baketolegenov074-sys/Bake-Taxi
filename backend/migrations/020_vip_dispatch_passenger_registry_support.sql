-- 020: VIP dispatch priority, passenger registry backfill, and park support contacts.
begin;

alter table public.taxi_drivers
  add column if not exists vip_priority boolean not null default false;

alter table public.taxi_orders
  add column if not exists exclusive_driver_id uuid references auth.users(id) on delete set null,
  add column if not exists exclusive_until timestamptz;

alter table public.taxi_passengers
  add column if not exists trips_count integer not null default 0 check (trips_count >= 0);

alter table public.park_settings
  add column if not exists support_phone text,
  add column if not exists support_whatsapp text,
  add column if not exists support_telegram text;

create index if not exists taxi_orders_exclusive_dispatch_idx
  on public.taxi_orders(exclusive_driver_id, exclusive_until)
  where status = 'searching' and driver_id is null;

-- Backfill one profile per normalized phone, retaining the most recently used account.
with phone_rollup as (
  select
    regexp_replace(trim(passenger_phone), '[^0-9+]', '', 'g') as phone_key,
    (array_agg(passenger_phone order by created_at desc))[1] as phone,
    (array_agg(passenger_id order by created_at desc))[1] as user_id,
    count(*)::integer as orders_count,
    count(*) filter (where status = 'completed')::integer as trips_count,
    max(created_at) as last_trip_at,
    (array_agg(passenger_name order by created_at desc))[1] as passenger_name
  from public.taxi_orders
  where nullif(trim(passenger_phone), '') is not null
  group by regexp_replace(trim(passenger_phone), '[^0-9+]', '', 'g')
),
one_profile_per_user as (
  select *, row_number() over (partition by user_id order by last_trip_at desc) as user_rank
  from phone_rollup
  where phone_key <> ''
)
insert into public.taxi_passengers(user_id, name, phone, platform, orders_count, trips_count, last_seen_at, updated_at)
select user_id, nullif(trim(passenger_name), ''), phone, 'android',
       orders_count, trips_count, coalesce(last_trip_at, now()), now()
from one_profile_per_user
where user_rank = 1
on conflict (user_id) do update set
  name = coalesce(excluded.name, public.taxi_passengers.name),
  phone = coalesce(excluded.phone, public.taxi_passengers.phone),
  orders_count = greatest(public.taxi_passengers.orders_count, excluded.orders_count),
  trips_count = greatest(public.taxi_passengers.trips_count, excluded.trips_count),
  last_seen_at = greatest(public.taxi_passengers.last_seen_at, excluded.last_seen_at),
  updated_at = now();

-- Maintain the trip count and last-trip date for future orders.
create or replace function public.taxi_passenger_count_order()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_phone text;
begin
  v_phone := nullif(trim(new.passenger_phone), '');
  insert into public.taxi_passengers(user_id, name, phone, orders_count, trips_count, last_seen_at, updated_at)
  values(new.passenger_id, nullif(trim(new.passenger_name), ''), v_phone,
         case when new.status='completed' then 1 else 0 end,
         case when new.status='completed' then 1 else 0 end,
         new.created_at, now())
  on conflict(user_id) do update set
    name=coalesce(excluded.name, public.taxi_passengers.name),
    phone=coalesce(excluded.phone, public.taxi_passengers.phone),
    orders_count=public.taxi_passengers.orders_count + 1,
    trips_count=public.taxi_passengers.trips_count + case when new.status='completed' then 1 else 0 end,
    last_seen_at=greatest(public.taxi_passengers.last_seen_at, new.created_at),
    updated_at=now();
  return new;
end;
$$;

-- Reconcile completed trips if an order transitions to completed after insertion.
create or replace function public.taxi_passenger_complete_trip_count()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if old.status is distinct from 'completed' and new.status='completed' then
    update public.taxi_passengers
       set trips_count=trips_count+1,
           last_seen_at=greatest(last_seen_at, new.updated_at),
           updated_at=now()
     where user_id=new.passenger_id;
  end if;
  return new;
end;
$$;
drop trigger if exists taxi_orders_passenger_completed_count on public.taxi_orders;
create trigger taxi_orders_passenger_completed_count
after update of status on public.taxi_orders
for each row execute function public.taxi_passenger_complete_trip_count();

-- Choose the nearest eligible VIP driver in a 15 km pickup radius.
create or replace function public.taxi_prepare_order_insert()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare v_uid uuid := auth.uid();
declare v_vip_driver uuid;
begin
  if v_uid is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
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
$$;

-- An exclusive order is visible only to its VIP driver until the 10-second window ends.
drop policy if exists taxi_orders_read_participants on public.taxi_orders;
create policy taxi_orders_read_participants on public.taxi_orders
for select to authenticated
using (
  passenger_id=(select auth.uid())
  or driver_id=(select auth.uid())
  or (
    status='searching'
    and driver_id is null
    and (exclusive_driver_id is null or exclusive_until is null
         or exclusive_until <= now() or exclusive_driver_id=(select auth.uid()))
    and exists (
      select 1 from public.taxi_drivers d
      where d.user_id=(select auth.uid())
        and d.approval_status='approved'
        and d.is_online=true
        and coalesce(d.is_blocked,false)=false
        and taxi_orders.service=any(d.services)
    )
  )
  or exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid()))
);

create or replace function public.taxi_accept_order(p_order_id uuid)
returns public.taxi_orders language plpgsql security definer set search_path=''
as $$
declare v_user_id uuid := auth.uid();
declare v_order public.taxi_orders;
begin
  if v_user_id is null then raise exception 'Требуется авторизация' using errcode='42501'; end if;
  select * into v_order from public.taxi_orders where id=p_order_id for update;
  if not found or v_order.status <> 'searching' or v_order.driver_id is not null then
    raise exception 'Заказ уже принят или недоступен' using errcode='23505';
  end if;
  if v_order.exclusive_driver_id is not null
     and v_order.exclusive_until > now()
     and v_order.exclusive_driver_id <> v_user_id then
    raise exception 'Заказ временно предложен VIP-водителю первой очереди' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.taxi_drivers d
    where d.user_id=v_user_id and d.approval_status='approved'
      and d.is_online and coalesce(d.is_blocked,false)=false
      and v_order.service=any(d.services)
  ) then raise exception 'Водитель не одобрен, не на линии или услуга не подходит' using errcode='42501'; end if;
  if exists(select 1 from public.taxi_orders o
    where o.driver_id=v_user_id and o.status in ('accepted','driverArriving','arrived','inProgress')) then
    raise exception 'Сначала завершите текущий заказ' using errcode='23505';
  end if;
  update public.taxi_orders
     set driver_id=v_user_id, status='accepted', exclusive_driver_id=null, exclusive_until=null, updated_at=now()
   where id=p_order_id and status='searching' and driver_id is null
   returning * into v_order;
  if not found then raise exception 'Заказ уже принят или недоступен' using errcode='23505'; end if;
  insert into public.taxi_order_events(order_id,actor_id,event_type,old_status,new_status)
  values(v_order.id,v_user_id,'accepted','searching','accepted');
  return v_order;
end;
$$;
revoke all on function public.taxi_accept_order(uuid) from public,anon;
grant execute on function public.taxi_accept_order(uuid) to authenticated;

create or replace function public.taxi_driver_skip_exclusive_order(p_order_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'Требуется авторизация' using errcode='42501'; end if;
  update public.taxi_orders
     set exclusive_until=now(), updated_at=now()
   where id=p_order_id and status='searching' and driver_id is null
     and exclusive_driver_id=auth.uid() and exclusive_until > now();
  if not found then raise exception 'Эксклюзивное предложение уже недоступно'; end if;
end;
$$;
revoke all on function public.taxi_driver_skip_exclusive_order(uuid) from public,anon;
grant execute on function public.taxi_driver_skip_exclusive_order(uuid) to authenticated;

create or replace function public.taxi_owner_set_driver_vip(p_pin text,p_driver_id uuid,p_enabled boolean)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.taxi_drivers set vip_priority=coalesce(p_enabled,false),updated_at=now()
   where user_id=p_driver_id;
  if not found then raise exception 'Водитель не найден'; end if;
end;
$$;
revoke all on function public.taxi_owner_set_driver_vip(text,uuid,boolean) from public,anon;
grant execute on function public.taxi_owner_set_driver_vip(text,uuid,boolean) to authenticated;

create or replace function public.taxi_owner_save_support_contacts(
  p_pin text,p_support_phone text,p_support_whatsapp text,p_support_telegram text
) returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.park_settings set
    support_phone=nullif(trim(p_support_phone),''),
    support_whatsapp=nullif(trim(p_support_whatsapp),''),
    support_telegram=nullif(trim(p_support_telegram),''),
    updated_at=now(),updated_by=auth.uid()
  where id=1;
end;
$$;
revoke all on function public.taxi_owner_save_support_contacts(text,text,text,text) from public,anon;
grant execute on function public.taxi_owner_save_support_contacts(text,text,text,text) to authenticated;

create or replace function public.taxi_public_support_contacts()
returns jsonb language sql stable security definer set search_path=''
as $$
  select jsonb_build_object(
    'support_phone',support_phone,
    'support_whatsapp',support_whatsapp,
    'support_telegram',support_telegram
  ) from public.park_settings where id=1;
$$;
revoke all on function public.taxi_public_support_contacts() from public;
grant execute on function public.taxi_public_support_contacts() to anon,authenticated;

-- Add VIP state to the owner driver's list without changing existing fields.
create or replace function public.taxi_owner_list_drivers()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id',d.user_id,'approval_status',d.approval_status,'services',d.services,
    'is_online',d.is_online,'is_blocked',d.is_blocked,'vip_priority',d.vip_priority,
    'balance_kzt',d.balance_kzt,'priority_score',d.priority_score,'cancels_today',d.cancels_today,
    'driver_name',coalesce(d.driver_name,u.raw_user_meta_data->>'full_name',u.raw_user_meta_data->>'name'),
    'driver_phone',coalesce(d.driver_phone,u.phone,u.raw_user_meta_data->>'phone'),
    'vehicle_make',coalesce(d.vehicle_make,u.raw_user_meta_data->>'vehicle_make'),
    'vehicle_color',coalesce(d.vehicle_color,u.raw_user_meta_data->>'vehicle_color'),
    'vehicle_plate',coalesce(d.vehicle_plate,u.raw_user_meta_data->>'vehicle_plate'),
    'driver_photo_url',coalesce(d.driver_photo_url,u.raw_user_meta_data->>'driver_photo_url'),
    'documents',case when jsonb_array_length(d.documents)>0 then d.documents else coalesce(u.raw_user_meta_data->'documents','[]'::jsonb) end,
    'location_lat',d.location_lat,'location_lon',d.location_lon,
    'location_bearing',d.location_bearing,'location_updated_at',d.location_updated_at
  )
  from public.taxi_drivers d left join auth.users u on u.id=d.user_id
  order by d.updated_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_drivers() from public,anon;
grant execute on function public.taxi_owner_list_drivers() to authenticated;

-- Extend the existing passenger list response with the exact trip count.
create or replace function public.taxi_owner_list_passengers()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id',p.user_id,'name',coalesce(p.name,u.raw_user_meta_data->>'name',u.raw_user_meta_data->>'full_name'),
    'phone',coalesce(p.phone,u.phone),'platform',p.platform,
    'orders_count',p.orders_count,'trips_count',p.trips_count,'last_seen_at',p.last_seen_at,
    'is_blacklisted',p.is_blacklisted,'blacklist_reason',p.blacklist_reason,'cancels_today',p.cancels_today
  )
  from public.taxi_passengers p left join auth.users u on u.id=p.user_id
  order by p.last_seen_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_passengers() from public,anon;
grant execute on function public.taxi_owner_list_passengers() to authenticated;

commit;
