-- 028: independent intercity route catalogue and booking mode.
begin;

create table if not exists public.intercity_routes (
  id uuid primary key default gen_random_uuid(),
  from_city text not null,
  to_city text not null,
  seat_price_kzt integer not null check (seat_price_kzt > 0),
  full_salon_price_kzt integer not null check (full_salon_price_kzt > 0),
  is_active boolean not null default true,
  sort_order integer not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint intercity_routes_cities_not_equal check (lower(trim(from_city)) <> lower(trim(to_city))),
  constraint intercity_routes_city_names check (
    char_length(trim(from_city)) between 2 and 100 and
    char_length(trim(to_city)) between 2 and 100
  )
);

create unique index if not exists intercity_routes_direction_unique
  on public.intercity_routes (lower(trim(from_city)), lower(trim(to_city)));
create index if not exists intercity_routes_active_sort_idx
  on public.intercity_routes (is_active, sort_order, from_city, to_city);

alter table public.intercity_routes enable row level security;
grant select on public.intercity_routes to anon, authenticated;
revoke insert, update, delete on public.intercity_routes from anon, authenticated;
drop policy if exists intercity_routes_read_active_or_owner on public.intercity_routes;
create policy intercity_routes_read_active_or_owner
  on public.intercity_routes for select to anon, authenticated
  using (
    is_active or exists (
      select 1 from public.taxi_admins a where a.user_id = (select auth.uid())
    )
  );

alter table public.taxi_orders
  add column if not exists from_city text,
  add column if not exists to_city text,
  add column if not exists booking_mode text not null default 'seats',
  add column if not exists seats_count integer not null default 1;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'taxi_orders_booking_mode_check') then
    alter table public.taxi_orders add constraint taxi_orders_booking_mode_check
      check (booking_mode in ('salon', 'seats'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'taxi_orders_seats_count_check') then
    alter table public.taxi_orders add constraint taxi_orders_seats_count_check
      check (seats_count between 1 and 4);
  end if;
end $$;

insert into public.intercity_routes
  (from_city,to_city,seat_price_kzt,full_salon_price_kzt,is_active,sort_order)
select v.from_city,v.to_city,v.seat_price_kzt,v.full_salon_price_kzt,true,v.sort_order
from (values
  ('Шымкент','Сарыагаш',3000,10000,10),
  ('Шымкент','Туркестан',4000,14000,20),
  ('Шымкент','Ленгер',1500,5000,30),
  ('Шымкент','Арысь',2500,9000,40),
  ('Шымкент','Кентау',4500,16000,50),
  ('Шымкент','Жетысай',4500,16000,60),
  ('Шымкент','Ташкент',5000,18000,70),
  ('Шымкент','Тараз',5000,18000,80)
) as v(from_city,to_city,seat_price_kzt,full_salon_price_kzt,sort_order)
where not exists (
  select 1 from public.intercity_routes r
  where lower(trim(r.from_city))=lower(v.from_city)
    and lower(trim(r.to_city))=lower(v.to_city)
);

create or replace function public.taxi_owner_upsert_intercity_route(
  p_pin text,
  p_id uuid,
  p_from_city text,
  p_to_city text,
  p_seat_price_kzt integer,
  p_full_salon_price_kzt integer,
  p_is_active boolean,
  p_sort_order integer
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_from_city is null or p_to_city is null
     or char_length(trim(p_from_city)) not between 2 and 100
     or char_length(trim(p_to_city)) not between 2 and 100
     or lower(trim(p_from_city))=lower(trim(p_to_city)) then
    raise exception 'Укажите корректные города отправления и назначения';
  end if;
  if p_seat_price_kzt is null or p_seat_price_kzt not between 1 and 5000000
     or p_full_salon_price_kzt is null or p_full_salon_price_kzt not between 1 and 5000000 then
    raise exception 'Укажите корректные цены в тенге';
  end if;
  if p_sort_order is null or p_sort_order not between 0 and 100000 then
    raise exception 'Некорректный порядок маршрута';
  end if;
  if exists (
    select 1 from public.intercity_routes r
    where lower(trim(r.from_city))=lower(trim(p_from_city))
      and lower(trim(r.to_city))=lower(trim(p_to_city))
      and (p_id is null or r.id<>p_id)
  ) then
    raise exception 'Такое направление уже существует';
  end if;

  if p_id is null then
    insert into public.intercity_routes
      (from_city,to_city,seat_price_kzt,full_salon_price_kzt,is_active,sort_order)
    values
      (trim(p_from_city),trim(p_to_city),p_seat_price_kzt,p_full_salon_price_kzt,p_is_active,p_sort_order)
    returning id into v_id;
  else
    update public.intercity_routes
       set from_city=trim(p_from_city),to_city=trim(p_to_city),
           seat_price_kzt=p_seat_price_kzt,full_salon_price_kzt=p_full_salon_price_kzt,
           is_active=p_is_active,sort_order=p_sort_order,updated_at=now()
     where id=p_id returning id into v_id;
    if v_id is null then raise exception 'Маршрут не найден'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.taxi_owner_set_intercity_route_active(
  p_pin text,p_id uuid,p_is_active boolean
) returns void
language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.intercity_routes set is_active=p_is_active,updated_at=now() where id=p_id;
  if not found then raise exception 'Маршрут не найден'; end if;
end;
$$;

create or replace function public.taxi_owner_delete_intercity_route(
  p_pin text,p_id uuid
) returns void
language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  delete from public.intercity_routes where id=p_id;
  if not found then raise exception 'Маршрут не найден'; end if;
end;
$$;

revoke all on function public.taxi_owner_upsert_intercity_route(text,uuid,text,text,integer,integer,boolean,integer) from public,anon;
revoke all on function public.taxi_owner_set_intercity_route_active(text,uuid,boolean) from public,anon;
revoke all on function public.taxi_owner_delete_intercity_route(text,uuid) from public,anon;
grant execute on function public.taxi_owner_upsert_intercity_route(text,uuid,text,text,integer,integer,boolean,integer) to authenticated;
grant execute on function public.taxi_owner_set_intercity_route_active(text,uuid,boolean) to authenticated;
grant execute on function public.taxi_owner_delete_intercity_route(text,uuid) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='taxi_orders')
     and not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='intercity_routes') then
    alter publication supabase_realtime add table public.intercity_routes;
  end if;
end $$;

commit;
