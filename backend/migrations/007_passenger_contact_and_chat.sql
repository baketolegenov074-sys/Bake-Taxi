-- Passenger contact details and order-scoped chat storage.
-- The driver client must be updated separately to display passenger details and exchange chat messages.

alter table public.taxi_orders
  add column if not exists passenger_name text,
  add column if not exists passenger_phone text;

alter table public.taxi_orders
  drop constraint if exists taxi_orders_passenger_name_length,
  add constraint taxi_orders_passenger_name_length
    check (passenger_name is null or char_length(passenger_name) <= 80),
  drop constraint if exists taxi_orders_passenger_phone_length,
  add constraint taxi_orders_passenger_phone_length
    check (passenger_phone is null or char_length(passenger_phone) between 7 and 24);

alter table public.taxi_drivers
  add column if not exists driver_name text,
  add column if not exists vehicle_make text,
  add column if not exists vehicle_color text,
  add column if not exists vehicle_plate text,
  add column if not exists driver_phone text,
  add column if not exists location_lat double precision,
  add column if not exists location_lon double precision,
  add column if not exists location_bearing double precision,
  add column if not exists location_updated_at timestamptz;

create table if not exists public.taxi_order_messages (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.taxi_orders(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);

create index if not exists taxi_order_messages_order_created_idx
  on public.taxi_order_messages(order_id, created_at);

alter table public.taxi_order_messages enable row level security;

drop policy if exists taxi_order_messages_read_participants on public.taxi_order_messages;
create policy taxi_order_messages_read_participants
  on public.taxi_order_messages for select to authenticated
  using (exists (
    select 1 from public.taxi_orders o
    where o.id = order_id
      and (o.passenger_id = (select auth.uid()) or o.driver_id = (select auth.uid()))
  ));

drop policy if exists taxi_order_messages_insert_participants on public.taxi_order_messages;
create policy taxi_order_messages_insert_participants
  on public.taxi_order_messages for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and exists (
      select 1 from public.taxi_orders o
      where o.id = order_id
        and (o.passenger_id = (select auth.uid()) or o.driver_id = (select auth.uid()))
        and o.status in ('accepted','driverArriving','inProgress')
    )
  );

grant select, insert on public.taxi_order_messages to authenticated;
grant usage, select on sequence public.taxi_order_messages_id_seq to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'taxi_order_messages'
     ) then
    alter publication supabase_realtime add table public.taxi_order_messages;
  end if;
end;
$$;
