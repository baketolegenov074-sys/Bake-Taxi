-- 017_owner_admin_discipline_demand_announcements.sql
-- Stage 2A: owner PIN-protected administration, demand controls and notices.
-- Does not alter owner PIN storage, wallet/balance data, or migrations 001-016.

begin;

-- Expand the catalogue to eleven unique services. The existing delivery row
-- becomes the automobile delivery category; three additional categories are added.
update public.taxi_service_tariffs
set title='Доставка (Авто)', vehicle_class='Доставка (Авто)', service='parcel',
    sort_order=40, updated_at=now()
where id='delivery';

insert into public.taxi_service_tariffs
  (id,title,service,vehicle_class,base_price_kzt,per_km_kzt,minimum_price_kzt,multiplier,sort_order)
values
  ('moped_courier','Курьер (Мопед)','mopedCourier','Курьер (Мопед)',250,80,400,1,45),
  ('minivan','Минивэн','minivan','Минивэн',400,130,900,1,55),
  ('sober_driver','Трезвый водитель','soberDriver','Трезвый водитель',800,120,1500,1,85)
on conflict (id) do update set
  title=excluded.title, service=excluded.service, vehicle_class=excluded.vehicle_class,
  sort_order=excluded.sort_order;
-- These three service groups map to the existing order-domain service types:
-- minivan and sober-driver are city taxi classes; moped courier is parcel delivery.
update public.taxi_service_tariffs set service='cityTaxi' where id in ('minivan','sober_driver');
update public.taxi_service_tariffs set service='parcel' where id='moped_courier';

-- Operational fields. Existing is_online and is_blocked are retained.
alter table public.taxi_orders
  add column if not exists payment_status text not null default 'unpaid';
alter table public.taxi_orders drop constraint if exists taxi_orders_payment_status_check;
alter table public.taxi_orders add constraint taxi_orders_payment_status_check
  check (payment_status in ('paid','unpaid','disputed'));

alter table public.taxi_passengers
  add column if not exists is_blacklisted boolean not null default false,
  add column if not exists blacklist_reason text,
  add column if not exists cancels_today integer not null default 0;
alter table public.taxi_passengers drop constraint if exists taxi_passengers_cancels_today_check;
alter table public.taxi_passengers add constraint taxi_passengers_cancels_today_check check (cancels_today >= 0);

alter table public.taxi_drivers
  add column if not exists priority_score integer not null default 0,
  add column if not exists cancels_today integer not null default 0;
alter table public.taxi_drivers drop constraint if exists taxi_drivers_cancels_today_check;
alter table public.taxi_drivers add constraint taxi_drivers_cancels_today_check check (cancels_today >= 0);

-- Add demand settings to the existing singleton row without touching its PIN
-- hash, commission, or wallet thresholds.
alter table public.park_settings
  add column if not exists surge_multiplier numeric(6,2) not null default 1.00,
  add column if not exists surge_bonus integer not null default 0,
  add column if not exists surge_label text not null default 'Обычный спрос';
alter table public.park_settings drop constraint if exists park_settings_surge_multiplier_check;
alter table public.park_settings add constraint park_settings_surge_multiplier_check
  check (surge_multiplier between 1 and 10);
alter table public.park_settings drop constraint if exists park_settings_surge_bonus_check;
alter table public.park_settings add constraint park_settings_surge_bonus_check check (surge_bonus >= 0);

create table if not exists public.user_warnings (
  id uuid primary key default gen_random_uuid(),
  target_role text not null check (target_role in ('driver','passenger')),
  target_id uuid not null references auth.users(id) on delete cascade,
  type text not null check (type in ('warning','block')),
  reason text not null check (char_length(trim(reason)) between 1 and 2000),
  blocked_until timestamptz,
  is_acknowledged boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists user_warnings_target_created_idx
  on public.user_warnings(target_id, created_at desc);

create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  audience text not null check (audience in ('all','drivers','passengers')),
  title text not null check (char_length(trim(title)) between 1 and 160),
  body text not null check (char_length(trim(body)) between 1 and 4000),
  created_at timestamptz not null default now()
);
create index if not exists announcements_created_idx on public.announcements(created_at desc);

create table if not exists public.announcement_reads (
  announcement_id uuid not null references public.announcements(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (announcement_id,user_id)
);

alter table public.user_warnings enable row level security;
alter table public.announcements enable row level security;
alter table public.announcement_reads enable row level security;

drop policy if exists user_warnings_owner_read on public.user_warnings;
create policy user_warnings_owner_read on public.user_warnings
  for select to authenticated
  using (exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid())));
drop policy if exists user_warnings_self_read on public.user_warnings;
create policy user_warnings_self_read on public.user_warnings
  for select to authenticated using (target_id=(select auth.uid()));

drop policy if exists announcements_audience_read on public.announcements;
create policy announcements_audience_read on public.announcements
  for select to authenticated using (
    exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid()))
    or audience='all'
    or (audience='drivers' and exists(select 1 from public.taxi_drivers d where d.user_id=(select auth.uid())))
    or (audience='passengers' and exists(select 1 from public.taxi_passengers p where p.user_id=(select auth.uid())))
  );

grant select on public.user_warnings, public.announcements to authenticated;
revoke all on public.announcement_reads from anon, authenticated;

-- Private-in-practice PIN assertion. Only the owner RPCs below invoke it;
-- direct calls from app roles are denied.
create or replace function public.taxi_owner_assert_pin(p_pin text)
returns void
language plpgsql security definer set search_path=''
as $$
declare v_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id=auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  if p_pin is null or length(p_pin)<4 or length(p_pin)>32 then
    raise exception 'Неверный PIN владельца' using errcode='42501';
  end if;
  select owner_pin_hash into v_hash from public.park_settings where id=1;
  if v_hash is null or extensions.crypt(p_pin,v_hash)<>v_hash then
    raise exception 'Неверный PIN владельца' using errcode='42501';
  end if;
end;
$$;
revoke all on function public.taxi_owner_assert_pin(text) from public, anon, authenticated;

-- Update the existing owner list RPC payloads with the new operational fields.
create or replace function public.taxi_owner_list_passengers()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id',p.user_id,
    'name',coalesce(p.name,u.raw_user_meta_data->>'name',u.raw_user_meta_data->>'full_name'),
    'phone',coalesce(p.phone,u.phone),
    'platform',p.platform,
    'orders_count',p.orders_count,
    'last_seen_at',p.last_seen_at,
    'is_blacklisted',p.is_blacklisted,
    'blacklist_reason',p.blacklist_reason,
    'cancels_today',p.cancels_today
  )
  from public.taxi_passengers p
  left join auth.users u on u.id=p.user_id
  order by p.last_seen_at desc;
end;
$$;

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
    'is_online',d.is_online,'is_blocked',d.is_blocked,'balance_kzt',d.balance_kzt,
    'driver_name',coalesce(d.driver_name,u.raw_user_meta_data->>'full_name',u.raw_user_meta_data->>'name'),
    'driver_phone',coalesce(d.driver_phone,u.phone,u.raw_user_meta_data->>'phone'),
    'vehicle_make',coalesce(d.vehicle_make,u.raw_user_meta_data->>'vehicle_make'),
    'vehicle_color',coalesce(d.vehicle_color,u.raw_user_meta_data->>'vehicle_color'),
    'vehicle_plate',coalesce(d.vehicle_plate,u.raw_user_meta_data->>'vehicle_plate'),
    'driver_photo_url',coalesce(d.driver_photo_url,u.raw_user_meta_data->>'driver_photo_url'),
    'documents',case when jsonb_array_length(d.documents)>0 then d.documents else coalesce(u.raw_user_meta_data->'documents','[]'::jsonb) end,
    'location_lat',d.location_lat,'location_lon',d.location_lon,
    'location_bearing',d.location_bearing,'location_updated_at',d.location_updated_at,
    'priority_score',d.priority_score,'cancels_today',d.cancels_today
  )
  from public.taxi_drivers d
  left join auth.users u on u.id=d.user_id
  order by d.updated_at desc;
end;
$$;

-- All new owner mutations require the live server-side PIN on every call.
create or replace function public.taxi_owner_update_tariff(
  p_pin text,p_id text,p_base_price_kzt integer,p_per_km_kzt integer,
  p_minimum_price_kzt integer,p_is_enabled boolean
) returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_base_price_kzt<0 or p_per_km_kzt<0 or p_minimum_price_kzt<0 then
    raise exception 'Цены не могут быть отрицательными';
  end if;
  update public.taxi_service_tariffs
    set base_price_kzt=p_base_price_kzt,per_km_kzt=p_per_km_kzt,
        minimum_price_kzt=p_minimum_price_kzt,is_enabled=p_is_enabled,
        updated_at=now(),updated_by=auth.uid()
    where id=p_id;
  if not found then raise exception 'Тариф не найден'; end if;
end;
$$;

create or replace function public.taxi_owner_take_driver_offline(p_pin text,p_driver_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.taxi_drivers set is_online=false,updated_at=now() where user_id=p_driver_id;
  if not found then raise exception 'Водитель не найден'; end if;
end;
$$;

create or replace function public.taxi_owner_send_warning(
  p_pin text,p_target_role text,p_target_id uuid,p_type text,p_reason text,p_blocked_until timestamptz default null
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_target_role not in ('driver','passenger') or p_type not in ('warning','block') then
    raise exception 'Недопустимый тип предупреждения';
  end if;
  if p_reason is null or char_length(trim(p_reason)) not between 1 and 2000 then
    raise exception 'Укажите причину';
  end if;
  if p_target_role='driver' then
    update public.taxi_drivers set is_blocked=case when p_type='block' then true else is_blocked end,
      is_online=case when p_type='block' then false else is_online end,updated_at=now()
      where user_id=p_target_id;
  else
    update public.taxi_passengers set is_blacklisted=case when p_type='block' then true else is_blacklisted end,
      blacklist_reason=case when p_type='block' then trim(p_reason) else blacklist_reason end,
      updated_at=now() where user_id=p_target_id;
  end if;
  if not found then raise exception 'Пользователь не найден'; end if;
  insert into public.user_warnings(target_role,target_id,type,reason,blocked_until)
    values(p_target_role,p_target_id,p_type,trim(p_reason),case when p_type='block' then p_blocked_until else null end)
    returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.taxi_owner_set_access(
  p_pin text,p_target_role text,p_target_id uuid,p_allowed boolean,p_reason text default 'Решение администрации'
) returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_target_role='driver' then
    update public.taxi_drivers set is_blocked=not p_allowed,
      is_online=case when p_allowed then is_online else false end,updated_at=now()
      where user_id=p_target_id;
  elsif p_target_role='passenger' then
    update public.taxi_passengers set is_blacklisted=not p_allowed,
      blacklist_reason=case when p_allowed then null else coalesce(nullif(trim(p_reason),''),'Решение администрации') end,
      updated_at=now() where user_id=p_target_id;
  else
    raise exception 'Недопустимая роль';
  end if;
  if not found then raise exception 'Пользователь не найден'; end if;
  if p_allowed then
    update public.user_warnings set blocked_until=now(),is_acknowledged=true
      where target_role=p_target_role and target_id=p_target_id and type='block'
        and (blocked_until is null or blocked_until>now());
  else
    insert into public.user_warnings(target_role,target_id,type,reason)
      values(p_target_role,p_target_id,'block',coalesce(nullif(trim(p_reason),''),'Доступ закрыт администрацией'));
  end if;
end;
$$;

create or replace function public.taxi_owner_set_payment_status(
  p_pin text,p_order_id uuid,p_status text
) returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_status not in ('paid','unpaid','disputed') then raise exception 'Недопустимый статус оплаты'; end if;
  update public.taxi_orders set payment_status=p_status,updated_at=now() where id=p_order_id;
  if not found then raise exception 'Заказ не найден'; end if;
end;
$$;

create or replace function public.taxi_owner_mark_order_unpaid_and_blacklist(
  p_pin text,p_order_id uuid,p_reason text
) returns void language plpgsql security definer set search_path=''
as $$
declare v_passenger_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  select passenger_id into v_passenger_id from public.taxi_orders where id=p_order_id for update;
  if not found then raise exception 'Заказ не найден'; end if;
  update public.taxi_orders set payment_status='unpaid',updated_at=now() where id=p_order_id;
  if v_passenger_id is not null then
    insert into public.taxi_passengers(user_id,is_blacklisted,blacklist_reason,updated_at)
      values(v_passenger_id,true,coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'),now())
    on conflict(user_id) do update set is_blacklisted=true,
      blacklist_reason=coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'),updated_at=now();
    insert into public.user_warnings(target_role,target_id,type,reason)
      values('passenger',v_passenger_id,'block',coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'));
  end if;
end;
$$;

create or replace function public.taxi_owner_set_demand(
  p_pin text,p_surge_multiplier numeric,p_surge_bonus integer,p_surge_label text
) returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_surge_multiplier<1 or p_surge_multiplier>10 or p_surge_bonus<0 then
    raise exception 'Недопустимые параметры повышенного спроса';
  end if;
  update public.park_settings set surge_multiplier=p_surge_multiplier,
    surge_bonus=p_surge_bonus,surge_label=coalesce(nullif(trim(p_surge_label),''),'Повышенный спрос'),
    updated_at=now(),updated_by=auth.uid() where id=1;
end;
$$;

create or replace function public.taxi_owner_send_announcement(
  p_pin text,p_audience text,p_title text,p_body text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_audience not in ('all','drivers','passengers') then raise exception 'Недопустимая аудитория'; end if;
  if p_title is null or char_length(trim(p_title)) not between 1 and 160
     or p_body is null or char_length(trim(p_body)) not between 1 and 4000 then
    raise exception 'Заполните заголовок и текст объявления';
  end if;
  insert into public.announcements(audience,title,body)
    values(p_audience,trim(p_title),trim(p_body)) returning id into v_id;
  return v_id;
end;
$$;

-- User-facing read/acknowledgement endpoints. They only expose the caller's
-- own notices and audience-matched announcements.
create or replace function public.taxi_user_get_admin_notices()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_uid uuid:=auth.uid();
  v_role text;
  v_blocked boolean:=false;
  v_reason text;
begin
  if v_uid is null then raise exception 'Требуется сессия' using errcode='42501'; end if;
  if exists(select 1 from public.taxi_drivers d where d.user_id=v_uid) then
    v_role:='driver';
    update public.taxi_drivers d set is_blocked=false,updated_at=now()
      where d.user_id=v_uid and d.is_blocked=true
      and not exists(select 1 from public.user_warnings w where w.target_id=v_uid and w.target_role='driver' and w.type='block' and (w.blocked_until is null or w.blocked_until>now()));
    select d.is_blocked into v_blocked from public.taxi_drivers d where d.user_id=v_uid;
  else
    v_role:='passenger';
    update public.taxi_passengers p set is_blacklisted=false,blacklist_reason=null,updated_at=now()
      where p.user_id=v_uid and p.is_blacklisted=true
      and not exists(select 1 from public.user_warnings w where w.target_id=v_uid and w.target_role='passenger' and w.type='block' and (w.blocked_until is null or w.blocked_until>now()));
    select p.is_blacklisted into v_blocked from public.taxi_passengers p where p.user_id=v_uid;
  end if;
  select w.reason into v_reason from public.user_warnings w
    where w.target_id=v_uid and w.target_role=v_role and w.type='block'
      and (w.blocked_until is null or w.blocked_until>now())
    order by w.created_at desc limit 1;
  if v_reason is null and v_blocked then v_reason:='Доступ ограничен администрацией'; end if;
  return jsonb_build_object(
    'role',v_role,'blocked',coalesce(v_blocked,false),'block_reason',v_reason,
    'warnings',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'reason',w.reason,'created_at',w.created_at))
      from public.user_warnings w where w.target_id=v_uid and w.target_role=v_role and w.type='warning' and not w.is_acknowledged),'[]'::jsonb),
    'announcements',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'body',a.body,'created_at',a.created_at) order by a.created_at desc)
      from public.announcements a where (a.audience='all' or a.audience=v_role||'s')
        and a.created_at>now()-interval '30 days'
        and not exists(select 1 from public.announcement_reads r where r.announcement_id=a.id and r.user_id=v_uid)),'[]'::jsonb)
  );
end;
$$;

create or replace function public.taxi_user_ack_warning(p_warning_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'Требуется сессия' using errcode='42501'; end if;
  update public.user_warnings set is_acknowledged=true
    where id=p_warning_id and target_id=auth.uid() and type='warning';
  if not found then raise exception 'Предупреждение не найдено'; end if;
end;
$$;

create or replace function public.taxi_user_ack_announcement(p_announcement_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'Требуется сессия' using errcode='42501'; end if;
  if not exists(select 1 from public.announcements a where a.id=p_announcement_id
    and (a.audience='all'
      or (a.audience='drivers' and exists(select 1 from public.taxi_drivers d where d.user_id=auth.uid()))
      or (a.audience='passengers' and exists(select 1 from public.taxi_passengers p where p.user_id=auth.uid())))) then
    raise exception 'Объявление недоступно';
  end if;
  insert into public.announcement_reads(announcement_id,user_id)
    values(p_announcement_id,auth.uid()) on conflict do nothing;
end;
$$;

create or replace function public.taxi_user_get_demand()
returns jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null then raise exception 'Требуется сессия' using errcode='42501'; end if;
  return (select jsonb_build_object('surge_multiplier',surge_multiplier,'surge_bonus',surge_bonus,'surge_label',surge_label)
    from public.park_settings where id=1);
end;
$$;

-- Only authenticated app sessions may invoke the scoped read/ack APIs.
revoke all on function public.taxi_owner_update_tariff(text,text,integer,integer,integer,boolean) from public,anon;
grant execute on function public.taxi_owner_update_tariff(text,text,integer,integer,integer,boolean) to authenticated;
revoke all on function public.taxi_owner_take_driver_offline(text,uuid) from public,anon;
grant execute on function public.taxi_owner_take_driver_offline(text,uuid) to authenticated;
revoke all on function public.taxi_owner_send_warning(text,text,uuid,text,text,timestamptz) from public,anon;
grant execute on function public.taxi_owner_send_warning(text,text,uuid,text,text,timestamptz) to authenticated;
revoke all on function public.taxi_owner_set_access(text,text,uuid,boolean,text) from public,anon;
grant execute on function public.taxi_owner_set_access(text,text,uuid,boolean,text) to authenticated;
revoke all on function public.taxi_owner_set_payment_status(text,uuid,text) from public,anon;
grant execute on function public.taxi_owner_set_payment_status(text,uuid,text) to authenticated;
revoke all on function public.taxi_owner_mark_order_unpaid_and_blacklist(text,uuid,text) from public,anon;
grant execute on function public.taxi_owner_mark_order_unpaid_and_blacklist(text,uuid,text) to authenticated;
revoke all on function public.taxi_owner_set_demand(text,numeric,integer,text) from public,anon;
grant execute on function public.taxi_owner_set_demand(text,numeric,integer,text) to authenticated;
revoke all on function public.taxi_owner_send_announcement(text,text,text,text) from public,anon;
grant execute on function public.taxi_owner_send_announcement(text,text,text,text) to authenticated;

revoke all on function public.taxi_user_get_admin_notices() from public,anon;
grant execute on function public.taxi_user_get_admin_notices() to authenticated;
revoke all on function public.taxi_user_ack_warning(uuid) from public,anon;
grant execute on function public.taxi_user_ack_warning(uuid) to authenticated;
revoke all on function public.taxi_user_ack_announcement(uuid) from public,anon;
grant execute on function public.taxi_user_ack_announcement(uuid) to authenticated;
revoke all on function public.taxi_user_get_demand() from public,anon;
grant execute on function public.taxi_user_get_demand() to authenticated;

-- Publish realtime notices and status changes to existing app subscriptions.
do $$
declare t text;
begin
  foreach t in array array['user_warnings','announcements','taxi_service_tariffs','taxi_orders','taxi_passengers','taxi_drivers'] loop
    if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I',t);
    end if;
  end loop;
end;
$$;

commit;
