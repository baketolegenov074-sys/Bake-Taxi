-- Owner cabinet schema and server-side RPCs. Base taxi tables are created by migrations 001-009.

create table if not exists public.park_settings (
  id smallint primary key default 1 check (id = 1),
  owner_pin_hash text not null,
  commission_percent numeric(5,2) not null default 10 check (commission_percent between 0 and 50),
  economy_pickup_kzt integer not null default 250 check (economy_pickup_kzt >= 0),
  economy_per_km_kzt integer not null default 100 check (economy_per_km_kzt >= 0),
  economy_min_kzt integer not null default 450 check (economy_min_kzt >= 0),
  comfort_multiplier numeric(5,2) not null default 1.25 check (comfort_multiplier between 1 and 5),
  comfort_min_kzt integer not null default 550 check (comfort_min_kzt >= 0),
  comfort_plus_multiplier numeric(5,2) not null default 1.50 check (comfort_plus_multiplier between 1 and 5),
  comfort_plus_min_kzt integer not null default 700 check (comfort_plus_min_kzt >= 0),
  minimum_driver_balance_kzt bigint not null default 0 check (minimum_driver_balance_kzt >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);
insert into public.park_settings(id, owner_pin_hash)
values (1, extensions.crypt('1234', extensions.gen_salt('bf')))
on conflict (id) do nothing;

create table if not exists public.taxi_driver_balance_transactions (
  id bigint generated always as identity primary key,
  driver_id uuid not null references auth.users(id),
  amount_kzt bigint not null check (amount_kzt <> 0),
  reason text not null check (char_length(trim(reason)) between 1 and 300),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default now()
);
create table if not exists public.taxi_sos_alerts (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references auth.users(id),
  order_id uuid references public.taxi_orders(id),
  latitude double precision check (latitude is null or latitude between -90 and 90),
  longitude double precision check (longitude is null or longitude between -180 and 180),
  message text,
  status text not null default 'new' check (status in ('new','resolved')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references auth.users(id)
);
create table if not exists public.taxi_map_points (
  id uuid primary key default gen_random_uuid(),
  category text not null check (category in ('sergek_camera','speed_limit_40','speed_limit_60','pedestrian_crossing','speed_bump')),
  title text not null default '',
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  source text not null default 'owner_admin',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id)
);
create index if not exists taxi_driver_balance_transactions_driver_created_idx on public.taxi_driver_balance_transactions(driver_id,created_at desc);
create index if not exists taxi_sos_alerts_status_created_idx on public.taxi_sos_alerts(status,created_at desc);
create index if not exists taxi_map_points_category_idx on public.taxi_map_points(category);
alter table public.park_settings enable row level security;
alter table public.taxi_driver_balance_transactions enable row level security;
alter table public.taxi_sos_alerts enable row level security;
alter table public.taxi_map_points enable row level security;

CREATE OR REPLACE FUNCTION public.taxi_owner_add_map_point(p_category text, p_title text, p_latitude double precision, p_longitude double precision)
 RETURNS taxi_map_points
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_point public.taxi_map_points;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  insert into public.taxi_map_points(category,title,latitude,longitude,created_by)
  values (p_category,coalesce(p_title,''),p_latitude,p_longitude,auth.uid())
  returning * into v_point;
  return v_point;
end;
$function$;
revoke all on function public.taxi_owner_add_map_point(p_category text, p_title text, p_latitude double precision, p_longitude double precision) from public, anon;
grant execute on function public.taxi_owner_add_map_point(p_category text, p_title text, p_latitude double precision, p_longitude double precision) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_adjust_driver_balance(p_driver_id uuid, p_amount_kzt bigint, p_reason text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_balance bigint;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  if p_amount_kzt = 0 or p_reason is null or length(trim(p_reason)) not between 1 and 300 then
    raise exception 'Укажите сумму и основание операции';
  end if;
  update public.taxi_drivers
    set balance_kzt = balance_kzt + p_amount_kzt, updated_at = now()
    where user_id = p_driver_id and balance_kzt + p_amount_kzt >= 0
    returning balance_kzt into v_balance;
  if not found then
    raise exception 'Водитель не найден или списание превышает баланс';
  end if;
  insert into public.taxi_driver_balance_transactions(driver_id, amount_kzt, reason, created_by)
    values (p_driver_id, p_amount_kzt, trim(p_reason), auth.uid());
  return v_balance;
end;
$function$;
revoke all on function public.taxi_owner_adjust_driver_balance(p_driver_id uuid, p_amount_kzt bigint, p_reason text) from public, anon;
grant execute on function public.taxi_owner_adjust_driver_balance(p_driver_id uuid, p_amount_kzt bigint, p_reason text) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_assign_driver(p_order_id uuid, p_driver_id uuid)
 RETURNS taxi_orders
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order public.taxi_orders; v_old text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  select * into v_order from public.taxi_orders where id = p_order_id for update;
  if not found or v_order.status <> 'searching' or v_order.driver_id is not null then
    raise exception 'Заказ уже назначен или не находится в поиске';
  end if;
  if not exists (
    select 1 from public.taxi_drivers d
    where d.user_id = p_driver_id and d.approval_status = 'approved'
      and d.is_online and not d.is_blocked and v_order.service = any(d.services)
  ) then
    raise exception 'Водитель не на линии, заблокирован или не подходит по тарифу';
  end if;
  if exists (
    select 1 from public.taxi_orders o where o.driver_id = p_driver_id
      and o.status in ('accepted','driverArriving','inProgress')
  ) then
    raise exception 'У водителя уже есть активный заказ';
  end if;
  v_old := v_order.status;
  update public.taxi_orders set driver_id = p_driver_id, status = 'accepted', updated_at = now()
    where id = p_order_id returning * into v_order;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, auth.uid(), 'owner_assigned_driver', v_old, 'accepted');
  return v_order;
end;
$function$;
revoke all on function public.taxi_owner_assign_driver(p_order_id uuid, p_driver_id uuid) from public, anon;
grant execute on function public.taxi_owner_assign_driver(p_order_id uuid, p_driver_id uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_cancel_order(p_order_id uuid)
 RETURNS taxi_orders
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order public.taxi_orders; v_old text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  select * into v_order from public.taxi_orders where id = p_order_id for update;
  if not found then raise exception 'Заказ не найден'; end if;
  if v_order.status in ('completed','cancelled') then
    raise exception 'Заказ уже завершён';
  end if;
  v_old := v_order.status;
  update public.taxi_orders set status = 'cancelled', updated_at = now()
    where id = p_order_id returning * into v_order;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, auth.uid(), 'owner_cancelled', v_old, 'cancelled');
  return v_order;
end;
$function$;
revoke all on function public.taxi_owner_cancel_order(p_order_id uuid) from public, anon;
grant execute on function public.taxi_owner_cancel_order(p_order_id uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_change_pin(p_current_pin text, p_new_pin text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  if p_current_pin is null or p_new_pin is null
     or length(p_new_pin) < 4 or length(p_new_pin) > 32 then
    return false;
  end if;
  select owner_pin_hash into v_hash from public.park_settings where id = 1 for update;
  if v_hash is null or extensions.crypt(p_current_pin, v_hash) <> v_hash then
    return false;
  end if;
  update public.park_settings
     set owner_pin_hash = extensions.crypt(p_new_pin, extensions.gen_salt('bf')),
         updated_at = now(), updated_by = auth.uid()
   where id = 1;
  return true;
end;
$function$;
revoke all on function public.taxi_owner_change_pin(p_current_pin text, p_new_pin text) from public, anon;
grant execute on function public.taxi_owner_change_pin(p_current_pin text, p_new_pin text) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_create_order(p_pickup jsonb, p_destination jsonb, p_service text, p_vehicle_class text, p_passenger_phone text, p_note text, p_price_kzt integer)
 RETURNS taxi_orders
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order public.taxi_orders;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  if p_passenger_phone is null or length(trim(p_passenger_phone)) < 7 then
    raise exception 'Укажите телефон клиента';
  end if;
  if p_service not in ('cityTaxi','intercity','parcel','freight','towTruck','mobileTire') then
    raise exception 'Неизвестный тариф';
  end if;
  insert into public.taxi_orders(
    passenger_id, passenger_name, passenger_phone, service, pickup, destination,
    vehicle_class, note, price_kzt
  ) values (
    auth.uid(), 'Заказ по телефону', trim(p_passenger_phone), p_service, p_pickup,
    p_destination, p_vehicle_class, nullif(trim(p_note), ''), greatest(p_price_kzt, 0)
  ) returning * into v_order;
  return v_order;
end;
$function$;
revoke all on function public.taxi_owner_create_order(p_pickup jsonb, p_destination jsonb, p_service text, p_vehicle_class text, p_passenger_phone text, p_note text, p_price_kzt integer) from public, anon;
grant execute on function public.taxi_owner_create_order(p_pickup jsonb, p_destination jsonb, p_service text, p_vehicle_class text, p_passenger_phone text, p_note text, p_price_kzt integer) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_dashboard_stats(p_day_start timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_commission numeric;
begin
  if auth.uid() is null or not exists (select 1 from public.taxi_admins a where a.user_id = auth.uid()) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  select commission_percent into v_commission from public.park_settings where id = 1;
  return jsonb_build_object(
    'revenue_today_kzt', coalesce((select sum(price_kzt) from public.taxi_orders where status = 'completed' and updated_at >= p_day_start), 0),
    'commission_today_kzt', coalesce((select round(sum(price_kzt) * v_commission / 100) from public.taxi_orders where status = 'completed' and updated_at >= p_day_start), 0),
    'drivers_online', (select count(*) from public.taxi_drivers where approval_status = 'approved' and is_online and not is_blocked),
    'active_orders', (select count(*) from public.taxi_orders where status in ('searching','accepted','driverArriving','inProgress'))
  );
end;
$function$;
revoke all on function public.taxi_owner_dashboard_stats(p_day_start timestamp with time zone) from public, anon;
grant execute on function public.taxi_owner_dashboard_stats(p_day_start timestamp with time zone) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_delete_map_point(p_point_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  delete from public.taxi_map_points where id = p_point_id;
end;
$function$;
revoke all on function public.taxi_owner_delete_map_point(p_point_id uuid) from public, anon;
grant execute on function public.taxi_owner_delete_map_point(p_point_id uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_financial_report(p_period_start timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_commission numeric;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  select commission_percent into v_commission from public.park_settings where id = 1;
  return jsonb_build_object(
    'completed_orders', (select count(*) from public.taxi_orders
      where status = 'completed' and updated_at >= p_period_start),
    'revenue_kzt', coalesce((select sum(price_kzt) from public.taxi_orders
      where status = 'completed' and updated_at >= p_period_start), 0),
    'commission_kzt', coalesce((select round(sum(price_kzt) * v_commission / 100)
      from public.taxi_orders where status = 'completed' and updated_at >= p_period_start), 0)
  );
end;
$function$;
revoke all on function public.taxi_owner_financial_report(p_period_start timestamp with time zone) from public, anon;
grant execute on function public.taxi_owner_financial_report(p_period_start timestamp with time zone) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_get_settings()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  return (select jsonb_build_object(
    'commission_percent', commission_percent,
    'economy_pickup_kzt', economy_pickup_kzt,
    'economy_per_km_kzt', economy_per_km_kzt,
    'economy_min_kzt', economy_min_kzt,
    'comfort_multiplier', comfort_multiplier,
    'comfort_min_kzt', comfort_min_kzt,
    'comfort_plus_multiplier', comfort_plus_multiplier,
    'comfort_plus_min_kzt', comfort_plus_min_kzt,
    'minimum_driver_balance_kzt', minimum_driver_balance_kzt,
    'updated_at', updated_at
  ) from public.park_settings where id = 1);
end;
$function$;
revoke all on function public.taxi_owner_get_settings() from public, anon;
grant execute on function public.taxi_owner_get_settings() to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_list_drivers()
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id', d.user_id,
    'approval_status', d.approval_status,
    'services', d.services,
    'is_online', d.is_online,
    'is_blocked', d.is_blocked,
    'balance_kzt', d.balance_kzt,
    'driver_name', coalesce(d.driver_name, u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name'),
    'driver_phone', coalesce(d.driver_phone, u.phone, u.raw_user_meta_data->>'phone'),
    'vehicle_make', coalesce(d.vehicle_make, u.raw_user_meta_data->>'vehicle_make'),
    'vehicle_color', coalesce(d.vehicle_color, u.raw_user_meta_data->>'vehicle_color'),
    'vehicle_plate', coalesce(d.vehicle_plate, u.raw_user_meta_data->>'vehicle_plate'),
    'driver_photo_url', coalesce(d.driver_photo_url, u.raw_user_meta_data->>'driver_photo_url'),
    'documents', case when jsonb_array_length(d.documents) > 0 then d.documents
      else coalesce(u.raw_user_meta_data->'documents', '[]'::jsonb) end,
    'location_lat', d.location_lat,
    'location_lon', d.location_lon,
    'location_bearing', d.location_bearing,
    'location_updated_at', d.location_updated_at
  )
  from public.taxi_drivers d
  left join auth.users u on u.id = d.user_id
  order by d.updated_at desc;
end;
$function$;
revoke all on function public.taxi_owner_list_drivers() from public, anon;
grant execute on function public.taxi_owner_list_drivers() to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_resolve_sos(p_alert_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  update public.taxi_sos_alerts set status = 'resolved', resolved_at = now(), resolved_by = auth.uid()
    where id = p_alert_id and status = 'new';
end;
$function$;
revoke all on function public.taxi_owner_resolve_sos(p_alert_id uuid) from public, anon;
grant execute on function public.taxi_owner_resolve_sos(p_alert_id uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_save_settings(p_pin text, p_commission_percent numeric, p_economy_pickup_kzt integer, p_economy_per_km_kzt integer, p_economy_min_kzt integer, p_comfort_multiplier numeric, p_comfort_min_kzt integer, p_comfort_plus_multiplier numeric, p_comfort_plus_min_kzt integer, p_minimum_driver_balance_kzt bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  select owner_pin_hash into v_hash from public.park_settings where id = 1 for update;
  if v_hash is null or p_pin is null or extensions.crypt(p_pin, v_hash) <> v_hash then
    raise exception 'Неверный PIN владельца' using errcode = '42501';
  end if;
  update public.park_settings set
    commission_percent = p_commission_percent,
    economy_pickup_kzt = p_economy_pickup_kzt,
    economy_per_km_kzt = p_economy_per_km_kzt,
    economy_min_kzt = p_economy_min_kzt,
    comfort_multiplier = p_comfort_multiplier,
    comfort_min_kzt = p_comfort_min_kzt,
    comfort_plus_multiplier = p_comfort_plus_multiplier,
    comfort_plus_min_kzt = p_comfort_plus_min_kzt,
    minimum_driver_balance_kzt = p_minimum_driver_balance_kzt,
    updated_at = now(), updated_by = auth.uid()
  where id = 1;
  return public.taxi_owner_get_settings();
end;
$function$;
revoke all on function public.taxi_owner_save_settings(p_pin text, p_commission_percent numeric, p_economy_pickup_kzt integer, p_economy_per_km_kzt integer, p_economy_min_kzt integer, p_comfort_multiplier numeric, p_comfort_min_kzt integer, p_comfort_plus_multiplier numeric, p_comfort_plus_min_kzt integer, p_minimum_driver_balance_kzt bigint) from public, anon;
grant execute on function public.taxi_owner_save_settings(p_pin text, p_commission_percent numeric, p_economy_pickup_kzt integer, p_economy_per_km_kzt integer, p_economy_min_kzt integer, p_comfort_multiplier numeric, p_comfort_min_kzt integer, p_comfort_plus_multiplier numeric, p_comfort_plus_min_kzt integer, p_minimum_driver_balance_kzt bigint) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_set_driver_access(p_driver_id uuid, p_allowed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  update public.taxi_drivers set
    is_blocked = not p_allowed,
    is_online = case when p_allowed then is_online else false end,
    updated_at = now()
  where user_id = p_driver_id;
  if not found then raise exception 'Водитель не найден'; end if;
end;
$function$;
revoke all on function public.taxi_owner_set_driver_access(p_driver_id uuid, p_allowed boolean) from public, anon;
grant execute on function public.taxi_owner_set_driver_access(p_driver_id uuid, p_allowed boolean) to authenticated;

CREATE OR REPLACE FUNCTION public.taxi_owner_verify_pin(p_pin text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  if p_pin is null or length(p_pin) < 4 or length(p_pin) > 32 then
    return false;
  end if;
  select owner_pin_hash into v_hash from public.park_settings where id = 1;
  return v_hash is not null and extensions.crypt(p_pin, v_hash) = v_hash;
end;
$function$;
revoke all on function public.taxi_owner_verify_pin(p_pin text) from public, anon;
grant execute on function public.taxi_owner_verify_pin(p_pin text) to authenticated;
