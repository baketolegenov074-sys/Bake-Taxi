-- 014: Owner moderation, service tariffs, passenger registry and support.
-- Existing migrations 001-013 are intentionally unchanged.
begin;

alter table public.taxi_map_points
  add column if not exists status text not null default 'approved',
  add column if not exists reviewed_at timestamptz,
  add column if not exists reviewed_by uuid references auth.users(id);
alter table public.taxi_map_points drop constraint if exists taxi_map_points_status_check;
alter table public.taxi_map_points add constraint taxi_map_points_status_check check (status in ('pending','approved','rejected'));
update public.taxi_map_points set status='approved' where status is null;
alter table public.taxi_map_points alter column status set default 'pending';

alter table public.road_reports add column if not exists moderation_status text;
update public.road_reports set moderation_status='approved' where moderation_status is null;
alter table public.road_reports alter column moderation_status set default 'pending';
alter table public.road_reports drop constraint if exists road_reports_moderation_status_check;
alter table public.road_reports add constraint road_reports_moderation_status_check check (moderation_status in ('pending','approved','rejected'));

create table if not exists public.taxi_service_tariffs (
 id text primary key, title text not null, service text not null, vehicle_class text,
 base_price_kzt integer not null default 0 check(base_price_kzt>=0),
 per_km_kzt integer not null default 0 check(per_km_kzt>=0),
 minimum_price_kzt integer not null default 0 check(minimum_price_kzt>=0),
 multiplier numeric(6,2) not null default 1 check(multiplier between 0 and 20),
 is_enabled boolean not null default true, sort_order integer not null default 100,
 updated_at timestamptz not null default now(), updated_by uuid references auth.users(id)
);
insert into public.taxi_service_tariffs(id,title,service,vehicle_class,base_price_kzt,per_km_kzt,minimum_price_kzt,multiplier,sort_order) values
 ('econom','Эконом','cityTaxi','Эконом',250,100,450,1,10),
 ('comfort','Комфорт','cityTaxi','Комфорт',250,100,550,1.25,20),
 ('comfort_plus','Комфорт+','cityTaxi','Комфорт+',250,100,700,1.5,30),
 ('delivery','Доставка','parcel','Доставка',300,100,500,1,40),
 ('intercity','Межгород','intercity','Межгород',500,120,1500,1,50),
 ('freight','Грузовой','freight','Грузовой',500,150,1500,1,60),
 ('tow_truck','Эвакуатор','towTruck','Эвакуатор',1000,200,3000,1,70),
 ('mobile_tire','Шиномонтаж','mobileTire','Шиномонтаж',500,100,1000,1,80)
on conflict(id) do nothing;
alter table public.taxi_service_tariffs enable row level security;
drop policy if exists taxi_tariffs_public_enabled_read on public.taxi_service_tariffs;
create policy taxi_tariffs_public_enabled_read on public.taxi_service_tariffs for select to anon,authenticated
 using(is_enabled or exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid())));
drop policy if exists taxi_tariffs_owner_update on public.taxi_service_tariffs;
create policy taxi_tariffs_owner_update on public.taxi_service_tariffs for update to authenticated
 using(exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid())))
 with check(exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid())));

create table if not exists public.taxi_passengers (
 user_id uuid primary key references auth.users(id) on delete cascade, name text, phone text,
 platform text not null default 'android' check(platform in ('android','ios_web')),
 orders_count integer not null default 0 check(orders_count>=0),
 last_seen_at timestamptz not null default now(), created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
alter table public.taxi_passengers enable row level security;
drop policy if exists taxi_passengers_read_self on public.taxi_passengers;
create policy taxi_passengers_read_self on public.taxi_passengers for select to authenticated using(user_id=(select auth.uid()));
drop policy if exists taxi_passengers_upsert_self on public.taxi_passengers;
create policy taxi_passengers_upsert_self on public.taxi_passengers for insert to authenticated with check(user_id=(select auth.uid()));
drop policy if exists taxi_passengers_update_self on public.taxi_passengers;
create policy taxi_passengers_update_self on public.taxi_passengers for update to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));

create or replace function public.taxi_passenger_touch(p_name text,p_phone text,p_platform text)
returns void language plpgsql security invoker set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Требуется сессия пассажира' using errcode='42501'; end if;
 if p_platform not in ('android','ios_web') then raise exception 'Недопустимая платформа'; end if;
 insert into public.taxi_passengers(user_id,name,phone,platform,last_seen_at,updated_at)
 values(auth.uid(),nullif(trim(p_name),''),nullif(trim(p_phone),''),p_platform,now(),now())
 on conflict(user_id) do update set name=coalesce(excluded.name,public.taxi_passengers.name),
 phone=coalesce(excluded.phone,public.taxi_passengers.phone),platform=excluded.platform,last_seen_at=now(),updated_at=now();
end $$;
grant execute on function public.taxi_passenger_touch(text,text,text) to authenticated;

create or replace function public.taxi_passenger_count_order()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 insert into public.taxi_passengers(user_id,orders_count,last_seen_at,updated_at)
 values(new.passenger_id,1,now(),now())
 on conflict(user_id) do update set orders_count=public.taxi_passengers.orders_count+1,last_seen_at=now(),updated_at=now();
 return new;
end $$;
drop trigger if exists taxi_orders_count_passenger on public.taxi_orders;
create trigger taxi_orders_count_passenger after insert on public.taxi_orders for each row execute function public.taxi_passenger_count_order();
revoke all on function public.taxi_passenger_count_order() from public, anon, authenticated;

create table if not exists public.support_tickets (
 id uuid primary key default gen_random_uuid(), sender_id uuid references auth.users(id) on delete set null,
 sender_role text not null check(sender_role in ('passenger','driver')), sender_name text, sender_phone text,
 message text not null check(char_length(trim(message)) between 1 and 4000), admin_reply text,
 status text not null default 'open' check(status in ('open','closed')), created_at timestamptz not null default now(),
 replied_at timestamptz, closed_at timestamptz
);
create index if not exists support_tickets_status_created_idx on public.support_tickets(status,created_at desc);
alter table public.support_tickets enable row level security;
drop policy if exists support_tickets_sender_insert on public.support_tickets;
create policy support_tickets_sender_insert on public.support_tickets for insert to authenticated with check(sender_id=(select auth.uid()));
drop policy if exists support_tickets_sender_read on public.support_tickets;
create policy support_tickets_sender_read on public.support_tickets for select to authenticated
 using(sender_id=(select auth.uid()) or exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid())));

create or replace function public.taxi_owner_list_passengers()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 return query select jsonb_build_object('user_id',p.user_id,'name',coalesce(p.name,u.raw_user_meta_data->>'name',u.raw_user_meta_data->>'full_name'),
 'phone',coalesce(p.phone,u.phone),'platform',p.platform,'orders_count',p.orders_count,'last_seen_at',p.last_seen_at)
 from public.taxi_passengers p left join auth.users u on u.id=p.user_id order by p.last_seen_at desc;
end $$;

create or replace function public.taxi_owner_list_support_tickets()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 return query select to_jsonb(t) from public.support_tickets t order by t.created_at desc;
end $$;

create or replace function public.taxi_owner_review_map_point(p_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 if p_status not in ('approved','rejected') then raise exception 'Недопустимый статус'; end if;
 update public.taxi_map_points set status=p_status,reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now() where id=p_id;
 if not found then raise exception 'Метка не найдена'; end if;
end $$;

create or replace function public.taxi_owner_review_road_report(p_id text,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 if p_status not in ('approved','rejected') then raise exception 'Недопустимый статус'; end if;
 update public.road_reports set moderation_status=p_status,reviewed_at=now(),reviewed_by=auth.uid(),
 status=case p_status when 'approved' then 'Подтверждено' else 'Отклонено' end where id=p_id;
 if not found then raise exception 'Метка не найдена'; end if;
end $$;

create or replace function public.taxi_submit_driver_map_point(p_category text,p_title text,p_latitude double precision,p_longitude double precision)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_drivers d where d.user_id=auth.uid()) then raise exception 'Только водитель может отправить метку' using errcode='42501'; end if;
 insert into public.taxi_map_points(category,title,latitude,longitude,source,created_by,status)
 values(p_category,coalesce(p_title,''),p_latitude,p_longitude,'driver',auth.uid(),'pending') returning id into v_id;
 return v_id;
end $$;

create or replace function public.taxi_owner_set_tariff_enabled(p_id text,p_enabled boolean)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 update public.taxi_service_tariffs set is_enabled=p_enabled,updated_at=now(),updated_by=auth.uid() where id=p_id;
 if not found then raise exception 'Тариф не найден'; end if;
end $$;

create or replace function public.taxi_owner_reply_support(p_id uuid,p_reply text,p_close boolean default false)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 if p_reply is null or char_length(trim(p_reply)) not between 1 and 4000 then raise exception 'Введите ответ'; end if;
 update public.support_tickets set admin_reply=trim(p_reply),replied_at=now(),status=case when p_close then 'closed' else status end,
 closed_at=case when p_close then now() else closed_at end where id=p_id;
 if not found then raise exception 'Обращение не найдено'; end if;
end $$;

create or replace function public.taxi_owner_close_support(p_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 update public.support_tickets set status='closed',closed_at=now() where id=p_id;
end $$;

create or replace function public.taxi_owner_delete_support(p_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 delete from public.support_tickets where id=p_id;
end $$;

create or replace function public.taxi_owner_delete_passenger(p_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 delete from public.taxi_passengers where user_id=p_id;
end $$;

create or replace function public.taxi_owner_delete_driver(p_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 if exists(select 1 from public.taxi_orders where driver_id=p_id and status in ('accepted','driverArriving','arrived','inProgress')) then raise exception 'Нельзя удалить водителя с активным заказом'; end if;
 delete from public.taxi_drivers where user_id=p_id;
end $$;

create or replace function public.taxi_owner_delete_order(p_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 if exists(select 1 from public.taxi_wallet_transactions where order_id=p_id) then raise exception 'Заказ связан с движением кошелька; удаление запрещено'; end if;
 delete from public.taxi_orders where id=p_id and status in ('completed','cancelled');
 if not found then raise exception 'Можно удалить только завершённый или отменённый заказ без операций кошелька'; end if;
end $$;

create or replace function public.taxi_owner_delete_cash_entry(p_id bigint)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then raise exception 'Нет прав владельца' using errcode='42501'; end if;
 delete from public.taxi_driver_balance_transactions where id=p_id;
 if not found then raise exception 'Запись кассы не найдена'; end if;
end $$;

do $$
declare v_table text;
begin
 foreach v_table in array array['taxi_service_tariffs','taxi_passengers','support_tickets'] loop
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=v_table) then
   execute format('alter publication supabase_realtime add table public.%I',v_table);
  end if;
 end loop;
end $$;

grant execute on function public.taxi_owner_list_passengers() to authenticated;
grant execute on function public.taxi_owner_list_support_tickets() to authenticated;
grant execute on function public.taxi_owner_review_map_point(uuid,text) to authenticated;
grant execute on function public.taxi_owner_review_road_report(text,text) to authenticated;
grant execute on function public.taxi_submit_driver_map_point(text,text,double precision,double precision) to authenticated;
grant execute on function public.taxi_owner_set_tariff_enabled(text,boolean) to authenticated;
grant execute on function public.taxi_owner_reply_support(uuid,text,boolean) to authenticated;
grant execute on function public.taxi_owner_close_support(uuid) to authenticated;
grant execute on function public.taxi_owner_delete_support(uuid) to authenticated;
grant execute on function public.taxi_owner_delete_passenger(uuid) to authenticated;
grant execute on function public.taxi_owner_delete_driver(uuid) to authenticated;
grant execute on function public.taxi_owner_delete_order(uuid) to authenticated;
grant execute on function public.taxi_owner_delete_cash_entry(bigint) to authenticated;

commit;