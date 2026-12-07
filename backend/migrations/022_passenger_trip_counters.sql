-- 022: Correct passenger total-order and completed-trip counters.
begin;
with order_totals as (
  select passenger_id,
         count(*)::integer as orders_count,
         count(*) filter(where status='completed')::integer as trips_count,
         max(created_at) as last_trip_at,
         (array_agg(passenger_phone order by created_at desc))[1] as phone,
         (array_agg(passenger_name order by created_at desc))[1] as passenger_name
  from public.taxi_orders
  group by passenger_id
)
update public.taxi_passengers p
set orders_count=o.orders_count,
    trips_count=o.trips_count,
    phone=coalesce(nullif(trim(o.phone),''),p.phone),
    name=coalesce(nullif(trim(o.passenger_name),''),p.name),
    last_seen_at=greatest(p.last_seen_at,o.last_trip_at),
    updated_at=now()
from order_totals o
where p.user_id=o.passenger_id;

create or replace function public.taxi_passenger_count_order()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  insert into public.taxi_passengers(user_id,name,phone,orders_count,trips_count,last_seen_at,updated_at)
  values(new.passenger_id,nullif(trim(new.passenger_name),''),nullif(trim(new.passenger_phone),''),1,
         case when new.status='completed' then 1 else 0 end,new.created_at,now())
  on conflict(user_id) do update set
    name=coalesce(excluded.name,public.taxi_passengers.name),
    phone=coalesce(excluded.phone,public.taxi_passengers.phone),
    orders_count=public.taxi_passengers.orders_count+1,
    trips_count=public.taxi_passengers.trips_count+case when new.status='completed' then 1 else 0 end,
    last_seen_at=greatest(public.taxi_passengers.last_seen_at,new.created_at),
    updated_at=now();
  return new;
end;
$$;
commit;
