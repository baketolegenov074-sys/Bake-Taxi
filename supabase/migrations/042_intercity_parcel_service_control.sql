-- Intercity parcel availability and owner-only history.
begin;

create table if not exists public.taxi_service_settings (
  setting_key text primary key,
  is_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

insert into public.taxi_service_settings(setting_key, is_enabled)
values ('intercity_parcels_enabled', true)
on conflict (setting_key) do nothing;

alter table public.taxi_service_settings enable row level security;

create or replace function public.taxi_intercity_parcels_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select s.is_enabled
      from public.taxi_service_settings s
     where s.setting_key = 'intercity_parcels_enabled'
  ), true);
$$;

create or replace function public.taxi_owner_set_intercity_parcels_enabled(
  p_pin text,
  p_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pin_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав администратора' using errcode = '42501';
  end if;

  select p.owner_pin_hash into v_pin_hash
    from public.park_settings p where p.id = 1;
  if p_pin is null or v_pin_hash is null
     or extensions.crypt(p_pin, v_pin_hash) <> v_pin_hash then
    raise exception 'Неверный PIN владельца' using errcode = '42501';
  end if;

  insert into public.taxi_service_settings(setting_key, is_enabled, updated_at, updated_by)
  values ('intercity_parcels_enabled', p_enabled, now(), auth.uid())
  on conflict (setting_key) do update
    set is_enabled = excluded.is_enabled,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;

  return p_enabled;
end;
$$;

create or replace function public.taxi_owner_list_intercity_parcels()
returns setof public.taxi_orders
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав администратора' using errcode = '42501';
  end if;

  return query
    select o.*
      from public.taxi_orders o
     where o.service = 'intercity'
       and o.booking_mode = 'parcel'
     order by o.created_at desc
     limit 500;
end;
$$;

create or replace function public.taxi_guard_intercity_parcel_availability()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.service = 'intercity'
     and new.booking_mode = 'parcel'
     and not public.taxi_intercity_parcels_enabled() then
    raise exception 'Приём междугородних посылок временно отключён'
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists taxi_guard_intercity_parcel_availability on public.taxi_orders;
create trigger taxi_guard_intercity_parcel_availability
before insert on public.taxi_orders
for each row execute function public.taxi_guard_intercity_parcel_availability();

revoke all on function public.taxi_owner_set_intercity_parcels_enabled(text, boolean) from public;
revoke all on function public.taxi_owner_list_intercity_parcels() from public;
grant execute on function public.taxi_intercity_parcels_enabled() to anon, authenticated;
grant execute on function public.taxi_owner_set_intercity_parcels_enabled(text, boolean) to authenticated;
grant execute on function public.taxi_owner_list_intercity_parcels() to authenticated;

commit;
