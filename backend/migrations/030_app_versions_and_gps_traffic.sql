-- 030: app update policy and GPS crowd-sourced traffic.
begin;

alter table public.park_settings
  add column if not exists client_min_version text not null default '1.0.0',
  add column if not exists client_update_url text,
  add column if not exists client_force_update boolean not null default false,
  add column if not exists driver_min_version text not null default '1.0.0',
  add column if not exists driver_update_url text,
  add column if not exists driver_force_update boolean not null default false,
  add column if not exists traffic_auto_enabled boolean not null default true,
  add column if not exists traffic_red_speed_kmh integer not null default 12,
  add column if not exists traffic_yellow_speed_kmh integer not null default 25,
  add column if not exists traffic_ttl_minutes integer not null default 15;

alter table public.park_settings
  drop constraint if exists park_settings_traffic_speed_check,
  add constraint park_settings_traffic_speed_check check (
    traffic_red_speed_kmh between 1 and 60
    and traffic_yellow_speed_kmh between traffic_red_speed_kmh and 120
    and traffic_ttl_minutes between 1 and 180
  );

alter table public.taxi_drivers
  add column if not exists active_tariffs text[] not null default '{}';
alter table public.taxi_drivers
  drop constraint if exists taxi_drivers_active_tariffs_check,
  add constraint taxi_drivers_active_tariffs_check check (
    active_tariffs <@ array[
      'econom','comfort','comfort_plus','minivan','sober_driver','moped_courier',
      'delivery','freight','intercity','tow_truck','mobile_tire'
    ]::text[]
  );

create table if not exists public.traffic_segments (
  id uuid primary key default gen_random_uuid(),
  segment_key text not null,
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  to_lat double precision check (to_lat is null or to_lat between -90 and 90),
  to_lng double precision check (to_lng is null or to_lng between -180 and 180),
  level text not null check (level in ('yellow','red','closed')),
  source text not null check (source in ('auto_gps','manual_admin')),
  avg_speed_kmh numeric(6,2),
  sample_count integer not null default 1 check (sample_count >= 1),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create unique index if not exists traffic_segments_key_source_uidx on public.traffic_segments(segment_key,source);
create index if not exists traffic_segments_expires_idx on public.traffic_segments(expires_at);
alter table public.traffic_segments enable row level security;
revoke all on table public.traffic_segments from anon,authenticated;
grant select on table public.traffic_segments to anon,authenticated;
drop policy if exists traffic_segments_read_live on public.traffic_segments;
create policy traffic_segments_read_live on public.traffic_segments
  for select to anon,authenticated using (expires_at > now());

create or replace function public.taxi_public_app_settings()
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'client_min_version',client_min_version,'client_update_url',client_update_url,
    'client_force_update',client_force_update,'driver_min_version',driver_min_version,
    'driver_update_url',driver_update_url,'driver_force_update',driver_force_update,
    'traffic_auto_enabled',traffic_auto_enabled,'traffic_red_speed_kmh',traffic_red_speed_kmh,
    'traffic_yellow_speed_kmh',traffic_yellow_speed_kmh,'traffic_ttl_minutes',traffic_ttl_minutes
  ) from public.park_settings where id=1
$$;

create or replace function public.taxi_owner_save_app_settings(
  p_pin text,p_client_min_version text,p_client_update_url text,p_client_force_update boolean,
  p_driver_min_version text,p_driver_update_url text,p_driver_force_update boolean,
  p_traffic_auto_enabled boolean,p_traffic_red_speed_kmh integer,
  p_traffic_yellow_speed_kmh integer,p_traffic_ttl_minutes integer
) returns void language plpgsql security definer set search_path = ''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if nullif(trim(p_client_min_version),'') is null or nullif(trim(p_driver_min_version),'') is null
     or p_traffic_red_speed_kmh not between 1 and 60
     or p_traffic_yellow_speed_kmh < p_traffic_red_speed_kmh
     or p_traffic_yellow_speed_kmh > 120
     or p_traffic_ttl_minutes not between 1 and 180
     or (nullif(trim(p_client_update_url),'') is not null and trim(p_client_update_url) !~ '^https?://')
     or (nullif(trim(p_driver_update_url),'') is not null and trim(p_driver_update_url) !~ '^https?://') then
    raise exception 'Некорректные настройки версии или пробок' using errcode='22023';
  end if;
  update public.park_settings set
    client_min_version=trim(p_client_min_version),client_update_url=nullif(trim(p_client_update_url),''),
    client_force_update=coalesce(p_client_force_update,false),driver_min_version=trim(p_driver_min_version),
    driver_update_url=nullif(trim(p_driver_update_url),''),driver_force_update=coalesce(p_driver_force_update,false),
    traffic_auto_enabled=coalesce(p_traffic_auto_enabled,false),traffic_red_speed_kmh=p_traffic_red_speed_kmh,
    traffic_yellow_speed_kmh=p_traffic_yellow_speed_kmh,traffic_ttl_minutes=p_traffic_ttl_minutes,
    updated_at=now(),updated_by=auth.uid() where id=1;
end;
$$;

create or replace function public.taxi_driver_update_traffic(
  p_lat double precision,p_lng double precision,p_to_lat double precision,
  p_to_lng double precision,p_speed_kmh numeric
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_red integer; v_yellow integer; v_ttl integer; v_key text; v_level text;
begin
  if auth.uid() is null then raise exception 'Требуется сессия' using errcode='42501'; end if;
  if p_lat is null or p_lat not between -90 and 90 or p_lng is null or p_lng not between -180 and 180
     or p_to_lat is null or p_to_lat not between -90 and 90 or p_to_lng is null or p_to_lng not between -180 and 180
     or p_speed_kmh is null or p_speed_kmh < 0 or p_speed_kmh > 220 then
    raise exception 'Некорректные GPS-данные' using errcode='22023';
  end if;
  if not exists(select 1 from public.taxi_drivers d where d.user_id=auth.uid()
    and d.is_online and d.approval_status='approved' and coalesce(d.is_blocked,false)=false) then
    raise exception 'Водитель не на линии' using errcode='42501';
  end if;
  select traffic_red_speed_kmh,traffic_yellow_speed_kmh,traffic_ttl_minutes
    into v_red,v_yellow,v_ttl from public.park_settings where id=1 and traffic_auto_enabled;
  if not found then return; end if;
  delete from public.traffic_segments where source='auto_gps' and expires_at<=now();
  v_key:=md5(concat_ws(':',round(p_lat::numeric,3),round(p_lng::numeric,3),round(p_to_lat::numeric,3),round(p_to_lng::numeric,3)));
  if p_speed_kmh>=v_yellow then
    delete from public.traffic_segments where segment_key=v_key and source='auto_gps'; return;
  end if;
  v_level:=case when p_speed_kmh<v_red then 'red' else 'yellow' end;
  insert into public.traffic_segments(segment_key,lat,lng,to_lat,to_lng,level,source,avg_speed_kmh,sample_count,created_by,expires_at)
  values(v_key,p_lat,p_lng,p_to_lat,p_to_lng,v_level,'auto_gps',p_speed_kmh,1,auth.uid(),now()+make_interval(mins=>v_ttl))
  on conflict(segment_key,source) do update set
    avg_speed_kmh=round((public.traffic_segments.avg_speed_kmh*public.traffic_segments.sample_count+excluded.avg_speed_kmh)/(public.traffic_segments.sample_count+1),2),
    sample_count=public.traffic_segments.sample_count+1,
    level=case when (public.traffic_segments.avg_speed_kmh*public.traffic_segments.sample_count+excluded.avg_speed_kmh)/(public.traffic_segments.sample_count+1)<v_red then 'red' else 'yellow' end,
    expires_at=excluded.expires_at,updated_at=now();
end;
$$;

create or replace function public.taxi_owner_add_traffic_segment(
  p_pin text,p_lat double precision,p_lng double precision,p_to_lat double precision,
  p_to_lng double precision,p_level text
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_id uuid; v_key text;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_lat is null or p_lat not between -90 and 90 or p_lng is null or p_lng not between -180 and 180
     or (p_to_lat is not null and p_to_lat not between -90 and 90)
     or (p_to_lng is not null and p_to_lng not between -180 and 180)
     or p_level not in ('yellow','red','closed') then
    raise exception 'Некорректная пробка или перекрытие' using errcode='22023';
  end if;
  v_key:=md5(concat_ws(':','manual',clock_timestamp(),auth.uid()));
  insert into public.traffic_segments(segment_key,lat,lng,to_lat,to_lng,level,source,created_by,expires_at)
  values(v_key,p_lat,p_lng,p_to_lat,p_to_lng,p_level,'manual_admin',auth.uid(),
    now()+make_interval(mins=>(select traffic_ttl_minutes from public.park_settings where id=1)))
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.taxi_owner_clear_traffic(p_pin text)
returns integer language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  delete from public.traffic_segments;
  get diagnostics v_count=row_count;
  return v_count;
end;
$$;

revoke execute on function public.taxi_public_app_settings() from public,anon;
revoke execute on function public.taxi_owner_save_app_settings(text,text,text,boolean,text,text,boolean,boolean,integer,integer,integer) from public,anon;
revoke execute on function public.taxi_driver_update_traffic(double precision,double precision,double precision,double precision,numeric) from public,anon;
revoke execute on function public.taxi_owner_add_traffic_segment(text,double precision,double precision,double precision,double precision,text) from public,anon;
revoke execute on function public.taxi_owner_clear_traffic(text) from public,anon;
grant execute on function public.taxi_public_app_settings() to authenticated;
grant execute on function public.taxi_owner_save_app_settings(text,text,text,boolean,text,text,boolean,boolean,integer,integer,integer) to authenticated;
grant execute on function public.taxi_driver_update_traffic(double precision,double precision,double precision,double precision,numeric) to authenticated;
grant execute on function public.taxi_owner_add_traffic_segment(text,double precision,double precision,double precision,double precision,text) to authenticated;
grant execute on function public.taxi_owner_clear_traffic(text) to authenticated;

commit;
