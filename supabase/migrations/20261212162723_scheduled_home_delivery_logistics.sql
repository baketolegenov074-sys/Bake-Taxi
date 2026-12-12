-- Planned home-delivery logistics. Separate from taxi_orders/express/intercity.
create table if not exists public.scheduled_cities (
 id uuid primary key default gen_random_uuid(), name text not null unique, region text,
 timezone text not null default 'Asia/Almaty', is_enabled boolean not null default false,
 display_message text not null default 'Скоро включится', sort_order integer not null default 100,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.scheduled_directions (
 id uuid primary key default gen_random_uuid(),
 origin_city_id uuid not null references public.scheduled_cities(id),
 destination_city_id uuid not null references public.scheduled_cities(id),
 is_enabled boolean not null default false, display_message text not null default 'Скоро включится',
 sort_order integer not null default 100, created_at timestamptz not null default now(),
 unique(origin_city_id,destination_city_id)
);
create table if not exists public.scheduled_zones (
 id uuid primary key default gen_random_uuid(), city_id uuid not null references public.scheduled_cities(id) on delete cascade,
 name text not null, polygon_geojson jsonb, is_enabled boolean not null default true,
 sort_order integer not null default 100, created_at timestamptz not null default now(), unique(city_id,name)
);
create table if not exists public.scheduled_collection_days (
 id uuid primary key default gen_random_uuid(), city_id uuid not null unique references public.scheduled_cities(id) on delete cascade,
 timezone text not null default 'Asia/Almaty', active_weekdays smallint[] not null default array[1,2,3,4,5,6,7]::smallint[],
 collection_cutoff_time time not null default '18:00', departure_time time not null default '08:00',
 delivery_window_start time not null default '09:00', delivery_window_end time not null default '20:00',
 is_enabled boolean not null default true, updated_at timestamptz not null default now(),
 check(cardinality(active_weekdays) between 1 and 7 and active_weekdays <@ array[1,2,3,4,5,6,7]::smallint[]),
 check(delivery_window_end>delivery_window_start)
);
create table if not exists public.scheduled_trips (
 id uuid primary key default gen_random_uuid(), city_id uuid not null references public.scheduled_cities(id),
 zone_id uuid references public.scheduled_zones(id), driver_id uuid not null references public.taxi_drivers(user_id),
 collection_day_id uuid references public.scheduled_collection_days(id), service_date date not null,
 departure_at timestamptz not null, status text not null default 'assigned'
 check(status in ('draft','planned','assigned','ready','in_progress','paused','completed','cancelled')),
 route_geometry jsonb, total_distance_km numeric(10,2), total_duration_seconds integer,
 started_at timestamptz, completed_at timestamptz, created_by uuid references auth.users(id),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.scheduled_parcels (
 id uuid primary key default gen_random_uuid(), customer_id uuid not null references auth.users(id),
 origin_city_id uuid not null references public.scheduled_cities(id),
 destination_city_id uuid not null references public.scheduled_cities(id),
 direction_id uuid not null references public.scheduled_directions(id), zone_id uuid references public.scheduled_zones(id),
 collection_day_id uuid references public.scheduled_collection_days(id), collection_date date not null, delivery_date date,
 sender_name text not null, sender_phone text not null, sender_address text not null,
 recipient_name text not null, recipient_phone text not null, recipient_address text not null,
 recipient_lat double precision, recipient_lng double precision, parcel_description text,
 weight_kg numeric(10,2), volume_m3 numeric(10,3),
 status text not null default 'awaiting_collection'
 check(status in ('awaiting_collection','collection_day','prepared','assigned_to_trip','in_transit','at_door','delivered','failed_delivery','returning','returned','cancelled')),
 trip_id uuid references public.scheduled_trips(id), failure_reason text, delivered_at timestamptz,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check((recipient_lat is null and recipient_lng is null) or (recipient_lat between -90 and 90 and recipient_lng between -180 and 180)),
 check((weight_kg is null or weight_kg>0) and (volume_m3 is null or volume_m3>0))
);
create table if not exists public.scheduled_trip_parcels (
 id uuid primary key default gen_random_uuid(), trip_id uuid not null references public.scheduled_trips(id) on delete cascade,
 parcel_id uuid not null unique references public.scheduled_parcels(id), stop_order integer not null default 0,
 status text not null default 'pending' check(status in ('pending','at_door','delivered','failed_delivery','skipped')),
 arrived_at timestamptz, completed_at timestamptz, created_at timestamptz not null default now(),
 unique(trip_id,stop_order)
);
create table if not exists public.scheduled_parcel_events (
 id bigint generated always as identity primary key, parcel_id uuid not null references public.scheduled_parcels(id) on delete cascade,
 actor_id uuid, actor_role text not null, from_status text, to_status text not null, note text,
 created_at timestamptz not null default now()
);
create table if not exists public.scheduled_delivery_confirmations (
 id uuid primary key default gen_random_uuid(), parcel_id uuid not null unique references public.scheduled_parcels(id),
 customer_id uuid not null references auth.users(id), confirmed_at timestamptz not null default now(),
 confirmation_method text not null default 'in_app'
);
create table if not exists public.scheduled_notifications (
 id bigint generated always as identity primary key, recipient_id uuid not null references auth.users(id) on delete cascade,
 parcel_id uuid references public.scheduled_parcels(id) on delete cascade, event_type text not null,
 title text not null, body text not null, delivery_status text not null default 'pending'
 check(delivery_status in ('pending','sent','failed','read')), created_at timestamptz not null default now(), sent_at timestamptz
);
create index if not exists scheduled_parcels_customer_created_idx on public.scheduled_parcels(customer_id,created_at desc);
create index if not exists scheduled_parcels_queue_idx on public.scheduled_parcels(destination_city_id,zone_id,collection_date,status);
create index if not exists scheduled_trips_driver_date_idx on public.scheduled_trips(driver_id,service_date desc,status);
create index if not exists scheduled_trip_parcels_trip_order_idx on public.scheduled_trip_parcels(trip_id,stop_order);
create index if not exists scheduled_parcel_events_parcel_idx on public.scheduled_parcel_events(parcel_id,created_at desc);
create index if not exists scheduled_notifications_recipient_idx on public.scheduled_notifications(recipient_id,created_at desc);

create or replace function public.scheduled_is_admin() returns boolean
language sql stable security invoker set search_path='' as $$
 select exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid()));
$$;
create or replace function public.scheduled_next_collection_date(p_city_id uuid) returns date
language plpgsql stable security definer set search_path='' as $$
declare s public.scheduled_collection_days%rowtype; local_now timestamp; d date; i integer;
begin
 select * into s from public.scheduled_collection_days where city_id=p_city_id and is_enabled;
 if not found then return null; end if;
 local_now:=now() at time zone s.timezone;
 for i in 0..14 loop
  d:=local_now::date+i;
  if extract(isodow from d)::smallint=any(s.active_weekdays) and (i>0 or local_now::time<s.collection_cutoff_time) then return d; end if;
 end loop;
 return null;
end; $$;
create or replace function public.scheduled_find_zone(p_city_id uuid,p_lat double precision,p_lng double precision)
returns uuid language plpgsql stable security definer set search_path='' as $$
declare z record; ring jsonb; i integer; n integer; x1 float8; y1 float8; x2 float8; y2 float8; inside boolean;
begin
 if p_lat is null or p_lng is null then return null; end if;
 for z in select id,polygon_geojson from public.scheduled_zones where city_id=p_city_id and is_enabled and polygon_geojson is not null order by sort_order,created_at loop
  ring:=z.polygon_geojson->'coordinates'->0;
  if jsonb_typeof(ring) is distinct from 'array' then continue; end if;
  n:=jsonb_array_length(ring); if n<4 then continue; end if; inside:=false;
  for i in 0..n-1 loop
   begin
    x1:=(ring->i->>0)::float8; y1:=(ring->i->>1)::float8;
    if i=0 then x2:=(ring->(n-1)->>0)::float8; y2:=(ring->(n-1)->>1)::float8;
    else x2:=(ring->(i-1)->>0)::float8; y2:=(ring->(i-1)->>1)::float8; end if;
   exception when others then continue; end;
   if ((y1>p_lat)<>(y2>p_lat)) and y2<>y1 and p_lng<((x2-x1)*(p_lat-y1)/(y2-y1)+x1) then inside:=not inside; end if;
  end loop;
  if inside then return z.id; end if;
 end loop; return null;
end; $$;
create or replace function public.scheduled_record_parcel_event() returns trigger
language plpgsql security definer set search_path='' as $$
declare f text; t text;
begin
 if tg_op='INSERT' then f:=null;t:=new.status; else
  if old.status is not distinct from new.status then return new; end if;
  f:=old.status;t:=new.status;
 end if;
 insert into public.scheduled_parcel_events(parcel_id,actor_id,actor_role,from_status,to_status,note)
 values(new.id,auth.uid(),case when public.scheduled_is_admin() then 'admin'
 when exists(select 1 from public.taxi_drivers d where d.user_id=auth.uid()) then 'driver' else 'customer' end,f,t,new.failure_reason);
 return new;
end; $$;
drop trigger if exists scheduled_parcel_event_insert on public.scheduled_parcels;
create trigger scheduled_parcel_event_insert after insert on public.scheduled_parcels for each row execute function public.scheduled_record_parcel_event();
drop trigger if exists scheduled_parcel_event_update on public.scheduled_parcels;
create trigger scheduled_parcel_event_update after update of status on public.scheduled_parcels for each row execute function public.scheduled_record_parcel_event();

create or replace function public.scheduled_create_parcel(
 p_origin_city_id uuid,p_destination_city_id uuid,p_direction_id uuid,
 p_sender_name text,p_sender_phone text,p_sender_address text,
 p_recipient_name text,p_recipient_phone text,p_recipient_address text,
 p_recipient_lat double precision default null,p_recipient_lng double precision default null,
 p_parcel_description text default null,p_weight_kg numeric default null,p_volume_m3 numeric default null
) returns uuid language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); cd date; sid uuid; zid uuid; pid uuid;
begin
 if u is null then raise exception 'Требуется сессия клиента'; end if;
 if length(trim(coalesce(p_sender_name,'')))<2 or length(trim(coalesce(p_sender_phone,'')))<7 or length(trim(coalesce(p_sender_address,'')))<5
 or length(trim(coalesce(p_recipient_name,'')))<2 or length(trim(coalesce(p_recipient_phone,'')))<7 or length(trim(coalesce(p_recipient_address,'')))<5 then
  raise exception 'Заполните отправителя, получателя и адреса';
 end if;
 if (p_recipient_lat is null)<>(p_recipient_lng is null) then raise exception 'Координаты получателя должны быть указаны вместе'; end if;
 if not exists(select 1 from public.scheduled_directions d join public.scheduled_cities o on o.id=d.origin_city_id
 join public.scheduled_cities c on c.id=d.destination_city_id where d.id=p_direction_id and d.origin_city_id=p_origin_city_id
 and d.destination_city_id=p_destination_city_id and d.is_enabled and o.is_enabled and c.is_enabled) then
  raise exception 'Это направление пока недоступно для заказа';
 end if;
 select id into sid from public.scheduled_collection_days where city_id=p_origin_city_id and is_enabled;
 cd:=public.scheduled_next_collection_date(p_origin_city_id);
 if cd is null then raise exception 'Для города пока не настроено расписание сбора'; end if;
 zid:=public.scheduled_find_zone(p_destination_city_id,p_recipient_lat,p_recipient_lng);
 insert into public.scheduled_parcels(customer_id,origin_city_id,destination_city_id,direction_id,zone_id,collection_day_id,collection_date,
 sender_name,sender_phone,sender_address,recipient_name,recipient_phone,recipient_address,recipient_lat,recipient_lng,parcel_description,weight_kg,volume_m3)
 values(u,p_origin_city_id,p_destination_city_id,p_direction_id,zid,sid,cd,trim(p_sender_name),trim(p_sender_phone),trim(p_sender_address),
 trim(p_recipient_name),trim(p_recipient_phone),trim(p_recipient_address),p_recipient_lat,p_recipient_lng,nullif(trim(coalesce(p_parcel_description,'')),''),
 p_weight_kg,p_volume_m3) returning id into pid;
 return pid;
end; $$;

create or replace function public.scheduled_admin_create_trip(p_pin text,p_city_id uuid,p_zone_id uuid,p_driver_id uuid,
 p_collection_day_id uuid,p_departure_at timestamptz,p_parcel_ids uuid[]) returns uuid
language plpgsql security definer set search_path='' as $$
declare tid uuid; cnt integer;
begin
 perform public.taxi_owner_assert_pin(p_pin);
 if coalesce(array_length(p_parcel_ids,1),0)=0 then raise exception 'Выберите хотя бы одну посылку'; end if;
 if not exists(select 1 from public.taxi_drivers d where d.user_id=p_driver_id and d.approval_status='approved' and coalesce(d.is_blocked,false)=false) then
  raise exception 'Водитель не прошёл проверку или заблокирован'; end if;
 perform p.id from public.scheduled_parcels p where p.id=any(p_parcel_ids) for update;
 select count(*) into cnt from public.scheduled_parcels p where p.id=any(p_parcel_ids) and p.destination_city_id=p_city_id
 and p.status in ('awaiting_collection','collection_day','prepared') and (p_zone_id is null or p.zone_id=p_zone_id);
 if cnt<>cardinality(p_parcel_ids) then raise exception 'Часть посылок уже назначена или относится к другой зоне'; end if;
 insert into public.scheduled_trips(city_id,zone_id,driver_id,collection_day_id,service_date,departure_at,status,created_by)
 values(p_city_id,p_zone_id,p_driver_id,p_collection_day_id,(p_departure_at at time zone 'Asia/Almaty')::date,p_departure_at,'assigned',auth.uid()) returning id into tid;
 insert into public.scheduled_trip_parcels(trip_id,parcel_id,stop_order)
 select tid,x,ord::integer from unnest(p_parcel_ids) with ordinality as u(x,ord);
 update public.scheduled_parcels set trip_id=tid,status='assigned_to_trip',updated_at=now() where id=any(p_parcel_ids);
 return tid;
end; $$;

create or replace function public.scheduled_driver_start_trip(p_trip_id uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.scheduled_trips t join public.taxi_drivers d on d.user_id=t.driver_id
 where t.id=p_trip_id and t.driver_id=auth.uid() and t.status in ('assigned','ready') and d.approval_status='approved' and coalesce(d.is_blocked,false)=false) then
  raise exception 'Рейс не назначен этому водителю или недоступен'; end if;
 update public.scheduled_trips set status='in_progress',started_at=now(),updated_at=now() where id=p_trip_id;
 update public.scheduled_parcels set status='in_transit',updated_at=now() where trip_id=p_trip_id and status='assigned_to_trip';
end; $$;

create or replace function public.scheduled_driver_arrive(p_parcel_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare customer uuid; trip uuid;
begin
 select p.customer_id,p.trip_id into customer,trip from public.scheduled_parcels p join public.scheduled_trips t on t.id=p.trip_id
 where p.id=p_parcel_id and t.driver_id=auth.uid() and t.status='in_progress' and p.status='in_transit';
 if not found then raise exception 'Посылка не назначена вашему активному рейсу'; end if;
 update public.scheduled_parcels set status='at_door',updated_at=now() where id=p_parcel_id;
 update public.scheduled_trip_parcels set status='at_door',arrived_at=now() where parcel_id=p_parcel_id and trip_id=trip;
 insert into public.scheduled_notifications(recipient_id,parcel_id,event_type,title,body)
 values(customer,p_parcel_id,'driver_arrived','Водитель на месте','Водитель прибыл. Пожалуйста, выйдите к двери или свяжитесь с ним.');
end; $$;

create or replace function public.scheduled_customer_confirm_delivery(p_parcel_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare trip uuid;
begin
 select trip_id into trip from public.scheduled_parcels where id=p_parcel_id and customer_id=auth.uid() and status='at_door' for update;
 if not found then raise exception 'Нет посылки, ожидающей вашего подтверждения'; end if;
 update public.scheduled_parcels set status='delivered',delivered_at=now(),updated_at=now() where id=p_parcel_id;
 update public.scheduled_trip_parcels set status='delivered',completed_at=now() where parcel_id=p_parcel_id;
 insert into public.scheduled_delivery_confirmations(parcel_id,customer_id) values(p_parcel_id,auth.uid());
 if not exists(select 1 from public.scheduled_trip_parcels where trip_id=trip and status not in ('delivered','failed_delivery','skipped')) then
  update public.scheduled_trips set status='completed',completed_at=now(),updated_at=now() where id=trip and status='in_progress';
 end if;
end; $$;

create or replace function public.scheduled_driver_report_failure(p_parcel_id uuid,p_reason text) returns void
language plpgsql security definer set search_path='' as $$
declare trip uuid;
begin
 select p.trip_id into trip from public.scheduled_parcels p join public.scheduled_trips t on t.id=p.trip_id
 where p.id=p_parcel_id and t.driver_id=auth.uid() and t.status='in_progress' and p.status in ('in_transit','at_door') for update of p;
 if not found then raise exception 'Посылка не относится к вашему активному рейсу'; end if;
 if length(trim(coalesce(p_reason,'')))<3 then raise exception 'Укажите причину недоставки'; end if;
 update public.scheduled_parcels set status='failed_delivery',failure_reason=trim(p_reason),updated_at=now() where id=p_parcel_id;
 update public.scheduled_trip_parcels set status='failed_delivery',completed_at=now() where parcel_id=p_parcel_id;
 if not exists(select 1 from public.scheduled_trip_parcels where trip_id=trip and status not in ('delivered','failed_delivery','skipped')) then
  update public.scheduled_trips set status='completed',completed_at=now(),updated_at=now() where id=trip and status='in_progress';
 end if;
end; $$;

create or replace function public.scheduled_driver_save_route(p_trip_id uuid,p_ordered_parcel_ids uuid[],p_route_geometry jsonb,p_distance_km numeric,p_duration_seconds integer)
returns void language plpgsql security definer set search_path='' as $$
declare total integer; matched integer;
begin
 if not exists(select 1 from public.scheduled_trips where id=p_trip_id and driver_id=auth.uid() and status in ('assigned','ready','in_progress')) then raise exception 'Рейс не назначен этому водителю'; end if;
 select count(*) into total from public.scheduled_trip_parcels where trip_id=p_trip_id;
 select count(*) into matched from public.scheduled_trip_parcels where trip_id=p_trip_id and parcel_id=any(p_ordered_parcel_ids);
 if total=0 or total<>coalesce(array_length(p_ordered_parcel_ids,1),0) or total<>matched then raise exception 'Порядок маршрута должен содержать все посылки рейса ровно один раз'; end if;
 update public.scheduled_trip_parcels tp set stop_order=o.ord::integer from unnest(p_ordered_parcel_ids) with ordinality o(parcel_id,ord)
 where tp.trip_id=p_trip_id and tp.parcel_id=o.parcel_id;
 update public.scheduled_trips set route_geometry=p_route_geometry,total_distance_km=p_distance_km,total_duration_seconds=p_duration_seconds,updated_at=now() where id=p_trip_id;
end; $$;

alter table public.scheduled_cities enable row level security;
alter table public.scheduled_directions enable row level security;
alter table public.scheduled_zones enable row level security;
alter table public.scheduled_collection_days enable row level security;
alter table public.scheduled_trips enable row level security;
alter table public.scheduled_parcels enable row level security;
alter table public.scheduled_trip_parcels enable row level security;
alter table public.scheduled_parcel_events enable row level security;
alter table public.scheduled_delivery_confirmations enable row level security;
alter table public.scheduled_notifications enable row level security;

grant select on public.scheduled_cities,public.scheduled_directions,public.scheduled_zones,public.scheduled_collection_days to anon,authenticated;
grant insert,update,delete on public.scheduled_cities,public.scheduled_directions,public.scheduled_zones,public.scheduled_collection_days to authenticated;
grant select on public.scheduled_parcels,public.scheduled_trips,public.scheduled_trip_parcels,public.scheduled_parcel_events,public.scheduled_delivery_confirmations,public.scheduled_notifications to authenticated;

create policy scheduled_public_city_read on public.scheduled_cities for select to anon,authenticated using(true);
create policy scheduled_public_direction_read on public.scheduled_directions for select to anon,authenticated using(true);
create policy scheduled_public_zone_read on public.scheduled_zones for select to anon,authenticated using(is_enabled=true or (select public.scheduled_is_admin()));
create policy scheduled_public_schedule_read on public.scheduled_collection_days for select to anon,authenticated using(is_enabled=true or (select public.scheduled_is_admin()));
create policy scheduled_admin_city_manage on public.scheduled_cities for all to authenticated using((select public.scheduled_is_admin())) with check((select public.scheduled_is_admin()));
create policy scheduled_admin_direction_manage on public.scheduled_directions for all to authenticated using((select public.scheduled_is_admin())) with check((select public.scheduled_is_admin()));
create policy scheduled_admin_zone_manage on public.scheduled_zones for all to authenticated using((select public.scheduled_is_admin())) with check((select public.scheduled_is_admin()));
create policy scheduled_admin_schedule_manage on public.scheduled_collection_days for all to authenticated using((select public.scheduled_is_admin())) with check((select public.scheduled_is_admin()));
create policy scheduled_parcel_read_scope on public.scheduled_parcels for select to authenticated using(customer_id=(select auth.uid()) or (select public.scheduled_is_admin()) or exists(select 1 from public.scheduled_trips t where t.id=trip_id and t.driver_id=(select auth.uid())));
create policy scheduled_trip_read_scope on public.scheduled_trips for select to authenticated using(driver_id=(select auth.uid()) or (select public.scheduled_is_admin()));
create policy scheduled_trip_parcels_read_scope on public.scheduled_trip_parcels for select to authenticated using(exists(select 1 from public.scheduled_trips t where t.id=trip_id and (t.driver_id=(select auth.uid()) or (select public.scheduled_is_admin()))));
create policy scheduled_parcel_events_read_scope on public.scheduled_parcel_events for select to authenticated using(exists(select 1 from public.scheduled_parcels p where p.id=parcel_id and (p.customer_id=(select auth.uid()) or (select public.scheduled_is_admin()) or exists(select 1 from public.scheduled_trips t where t.id=p.trip_id and t.driver_id=(select auth.uid())))));
create policy scheduled_confirmation_read_scope on public.scheduled_delivery_confirmations for select to authenticated using(customer_id=(select auth.uid()) or (select public.scheduled_is_admin()));
create policy scheduled_notification_read_scope on public.scheduled_notifications for select to authenticated using(recipient_id=(select auth.uid()));

revoke all on public.scheduled_parcels,public.scheduled_trips,public.scheduled_trip_parcels,public.scheduled_parcel_events,public.scheduled_delivery_confirmations,public.scheduled_notifications from anon,authenticated;
grant select on public.scheduled_parcels,public.scheduled_trips,public.scheduled_trip_parcels,public.scheduled_parcel_events,public.scheduled_delivery_confirmations,public.scheduled_notifications to authenticated;
revoke all on function public.scheduled_is_admin() from public,anon; grant execute on function public.scheduled_is_admin() to authenticated;
revoke all on function public.scheduled_next_collection_date(uuid) from public,anon,authenticated;
revoke all on function public.scheduled_find_zone(uuid,double precision,double precision) from public,anon,authenticated;
revoke all on function public.scheduled_record_parcel_event() from public,anon,authenticated;
revoke all on function public.scheduled_create_parcel(uuid,uuid,uuid,text,text,text,text,text,text,double precision,double precision,text,numeric,numeric) from public,anon;
grant execute on function public.scheduled_create_parcel(uuid,uuid,uuid,text,text,text,text,text,text,double precision,double precision,text,numeric,numeric) to authenticated;
revoke all on function public.scheduled_admin_create_trip(text,uuid,uuid,uuid,uuid,timestamptz,uuid[]) from public,anon;
grant execute on function public.scheduled_admin_create_trip(text,uuid,uuid,uuid,uuid,timestamptz,uuid[]) to authenticated;
revoke all on function public.scheduled_driver_start_trip(uuid) from public,anon; grant execute on function public.scheduled_driver_start_trip(uuid) to authenticated;
revoke all on function public.scheduled_driver_arrive(uuid) from public,anon; grant execute on function public.scheduled_driver_arrive(uuid) to authenticated;
revoke all on function public.scheduled_customer_confirm_delivery(uuid) from public,anon; grant execute on function public.scheduled_customer_confirm_delivery(uuid) to authenticated;
revoke all on function public.scheduled_driver_report_failure(uuid,text) from public,anon; grant execute on function public.scheduled_driver_report_failure(uuid,text) to authenticated;
revoke all on function public.scheduled_driver_save_route(uuid,uuid[],jsonb,numeric,integer) from public,anon; grant execute on function public.scheduled_driver_save_route(uuid,uuid[],jsonb,numeric,integer) to authenticated;

insert into public.scheduled_cities(name,region,timezone,is_enabled,display_message,sort_order)
values('Шымкент','Туркестанская область','Asia/Almaty',true,'',1) on conflict(name) do update set is_enabled=true,updated_at=now();
insert into public.scheduled_directions(origin_city_id,destination_city_id,is_enabled,display_message,sort_order)
select id,id,true,'',1 from public.scheduled_cities where name='Шымкент' on conflict(origin_city_id,destination_city_id) do update set is_enabled=true;
insert into public.scheduled_collection_days(city_id,timezone,active_weekdays,collection_cutoff_time,departure_time,delivery_window_start,delivery_window_end,is_enabled)
select id,'Asia/Almaty',array[1,2,3,4,5,6,7]::smallint[],'18:00','08:00','09:00','20:00',true from public.scheduled_cities where name='Шымкент'
on conflict(city_id) do nothing;

do $$ begin
 if exists(select 1 from pg_publication where pubname='supabase_realtime') then
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='scheduled_parcels') then execute 'alter publication supabase_realtime add table public.scheduled_parcels'; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='scheduled_trips') then execute 'alter publication supabase_realtime add table public.scheduled_trips'; end if;
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='scheduled_notifications') then execute 'alter publication supabase_realtime add table public.scheduled_notifications'; end if;
 end if;
end $$;
