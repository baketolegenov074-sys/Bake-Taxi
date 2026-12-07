-- 018: private driver document review and PIN-protected map moderation.
begin;

alter table public.taxi_drivers
  add column if not exists verification_status text not null default 'draft',
  add column if not exists rejection_reason text,
  add column if not exists driver_license_front_url text,
  add column if not exists driver_license_back_url text,
  add column if not exists car_reg_front_url text,
  add column if not exists car_reg_back_url text,
  add column if not exists car_photo_url text;

alter table public.taxi_drivers drop constraint if exists taxi_drivers_verification_status_check;
alter table public.taxi_drivers add constraint taxi_drivers_verification_status_check
  check (verification_status in ('draft','pending','approved','rejected'));

-- Legacy accounts without a complete five-image set must submit documents before going online.
update public.taxi_drivers
set verification_status = case
      when nullif(driver_license_front_url,'') is not null
       and nullif(driver_license_back_url,'') is not null
       and nullif(car_reg_front_url,'') is not null
       and nullif(car_reg_back_url,'') is not null
       and nullif(car_photo_url,'') is not null
      then 'approved' else 'draft' end,
    is_online = case
      when nullif(driver_license_front_url,'') is not null
       and nullif(driver_license_back_url,'') is not null
       and nullif(car_reg_front_url,'') is not null
       and nullif(car_reg_back_url,'') is not null
       and nullif(car_photo_url,'') is not null
      then is_online else false end,
    approval_status = case
      when nullif(driver_license_front_url,'') is not null
       and nullif(driver_license_back_url,'') is not null
       and nullif(car_reg_front_url,'') is not null
       and nullif(car_reg_back_url,'') is not null
       and nullif(car_photo_url,'') is not null
      then approval_status else 'pending' end;

create index if not exists taxi_drivers_verification_status_idx
  on public.taxi_drivers(verification_status, updated_at desc);

-- Sensitive driver documents are private. Driver uploads only into their own UUID folder.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('driver-docs','driver-docs',false,12582912,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
set public=false, file_size_limit=12582912,
    allowed_mime_types=array['image/jpeg','image/png','image/webp'];

drop policy if exists driver_docs_driver_insert on storage.objects;
create policy driver_docs_driver_insert on storage.objects
for insert to authenticated
with check (
  bucket_id='driver-docs'
  and (storage.foldername(name))[1]=(select auth.uid())::text
  and exists(select 1 from public.taxi_drivers d where d.user_id=(select auth.uid()))
);

drop policy if exists driver_docs_owner_read on storage.objects;
create policy driver_docs_owner_read on storage.objects
for select to authenticated
using (
  bucket_id='driver-docs'
  and exists(select 1 from public.taxi_admins a where a.user_id=(select auth.uid()))
);

-- A driver cannot read other drivers' private documents.
drop policy if exists driver_docs_self_read on storage.objects;
create policy driver_docs_self_read on storage.objects
for select to authenticated
using (
  bucket_id='driver-docs'
  and (storage.foldername(name))[1]=(select auth.uid())::text
);

create or replace function public.taxi_driver_submit_documents(
  p_driver_license_front_url text,
  p_driver_license_back_url text,
  p_car_reg_front_url text,
  p_car_reg_back_url text,
  p_car_photo_url text
) returns text
language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := auth.uid();
declare v_path text;
begin
  if v_uid is null or not exists(select 1 from public.taxi_drivers d where d.user_id=v_uid) then
    raise exception 'Профиль водителя не найден' using errcode='42501';
  end if;
  foreach v_path in array array[
    p_driver_license_front_url,p_driver_license_back_url,
    p_car_reg_front_url,p_car_reg_back_url,p_car_photo_url
  ] loop
    if v_path is null or v_path !~ ('^'||v_uid::text||'/[A-Za-z0-9_.-]+$')
       or not exists(select 1 from storage.objects o where o.bucket_id='driver-docs' and o.name=v_path) then
      raise exception 'Не все документы загружены в защищённое хранилище';
    end if;
  end loop;
  update public.taxi_drivers
  set driver_license_front_url=p_driver_license_front_url,
      driver_license_back_url=p_driver_license_back_url,
      car_reg_front_url=p_car_reg_front_url,
      car_reg_back_url=p_car_reg_back_url,
      car_photo_url=p_car_photo_url,
      verification_status='pending',
      rejection_reason=null,
      approval_status='pending',
      is_online=false,
      updated_at=now()
  where user_id=v_uid;
  return 'pending';
end;
$$;
revoke all on function public.taxi_driver_submit_documents(text,text,text,text,text) from public, anon;
grant execute on function public.taxi_driver_submit_documents(text,text,text,text,text) to authenticated;

create or replace function public.taxi_owner_list_driver_documents()
returns setof jsonb
language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id',d.user_id,'driver_name',d.driver_name,'driver_phone',d.driver_phone,
    'vehicle_make',d.vehicle_make,'vehicle_color',d.vehicle_color,'vehicle_plate',d.vehicle_plate,
    'verification_status',d.verification_status,'rejection_reason',d.rejection_reason,
    'driver_license_front_url',d.driver_license_front_url,
    'driver_license_back_url',d.driver_license_back_url,
    'car_reg_front_url',d.car_reg_front_url,'car_reg_back_url',d.car_reg_back_url,
    'car_photo_url',d.car_photo_url,'updated_at',d.updated_at
  )
  from public.taxi_drivers d
  where d.verification_status in ('draft','pending','rejected')
  order by case d.verification_status when 'pending' then 0 when 'rejected' then 1 else 2 end,d.updated_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_driver_documents() from public, anon;
grant execute on function public.taxi_owner_list_driver_documents() to authenticated;

create or replace function public.taxi_owner_approve_driver_documents(p_pin text,p_driver_id uuid)
returns void
language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.taxi_drivers
  set verification_status='approved', rejection_reason=null,
      approval_status='approved', updated_at=now()
  where user_id=p_driver_id
    and driver_license_front_url is not null and driver_license_back_url is not null
    and car_reg_front_url is not null and car_reg_back_url is not null
    and car_photo_url is not null;
  if not found then raise exception 'Водитель не найден или комплект документов неполный'; end if;
end;
$$;
revoke all on function public.taxi_owner_approve_driver_documents(text,uuid) from public, anon;
grant execute on function public.taxi_owner_approve_driver_documents(text,uuid) to authenticated;

create or replace function public.taxi_owner_reject_driver_documents(p_pin text,p_driver_id uuid,p_reason text)
returns void
language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_reason is null or char_length(trim(p_reason)) not between 1 and 1000 then
    raise exception 'Укажите причину отклонения';
  end if;
  update public.taxi_drivers
  set verification_status='rejected', rejection_reason=trim(p_reason),
      approval_status='pending', is_online=false, updated_at=now()
  where user_id=p_driver_id;
  if not found then raise exception 'Водитель не найден'; end if;
end;
$$;
revoke all on function public.taxi_owner_reject_driver_documents(text,uuid,text) from public, anon;
grant execute on function public.taxi_owner_reject_driver_documents(text,uuid,text) to authenticated;

-- Replace the old no-PIN map RPCs. No direct table delete or old overload remains.
drop function if exists public.taxi_owner_add_map_point(text,text,double precision,double precision);
drop function if exists public.taxi_owner_delete_map_point(uuid);
drop function if exists public.taxi_owner_review_map_point(uuid,text);

create function public.taxi_owner_add_map_point(
  p_pin text,p_category text,p_title text,p_latitude double precision,p_longitude double precision
) returns public.taxi_map_points
language plpgsql security definer set search_path=''
as $$
declare v_point public.taxi_map_points;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_category is null or char_length(trim(p_category)) not between 1 and 80
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null or p_longitude not between -180 and 180 then
    raise exception 'Некорректная метка карты';
  end if;
  insert into public.taxi_map_points(category,title,latitude,longitude,source,created_by,status,reviewed_at,reviewed_by)
  values(trim(p_category),coalesce(p_title,''),p_latitude,p_longitude,'owner_admin',auth.uid(),'approved',now(),auth.uid())
  returning * into v_point;
  return v_point;
end;
$$;
revoke all on function public.taxi_owner_add_map_point(text,text,text,double precision,double precision) from public, anon;
grant execute on function public.taxi_owner_add_map_point(text,text,text,double precision,double precision) to authenticated;

create function public.taxi_owner_delete_map_point(p_pin text,p_point_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  delete from public.taxi_map_points where id=p_point_id;
  if not found then raise exception 'Метка уже удалена или не найдена'; end if;
end;
$$;
revoke all on function public.taxi_owner_delete_map_point(text,uuid) from public, anon;
grant execute on function public.taxi_owner_delete_map_point(text,uuid) to authenticated;

create function public.taxi_owner_review_map_point(p_pin text,p_id uuid,p_status text)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_status not in ('approved','rejected') then raise exception 'Недопустимый статус'; end if;
  update public.taxi_map_points
  set status=p_status,reviewed_at=now(),reviewed_by=auth.uid(),updated_at=now()
  where id=p_id;
  if not found then raise exception 'Метка не найдена'; end if;
end;
$$;
revoke all on function public.taxi_owner_review_map_point(text,uuid,text) from public, anon;
grant execute on function public.taxi_owner_review_map_point(text,uuid,text) to authenticated;

create or replace function public.taxi_driver_guard_online_verification()
returns trigger language plpgsql set search_path=''
as $$
begin
  if new.is_online and (
    new.verification_status <> 'approved'
    or new.approval_status <> 'approved'
    or new.is_blocked
  ) then
    raise exception 'Документы водителя не одобрены или доступ заблокирован' using errcode='42501';
  end if;
  return new;
end;
$$;
drop trigger if exists taxi_driver_guard_online_verification on public.taxi_drivers;
create trigger taxi_driver_guard_online_verification
before insert or update of is_online,verification_status,approval_status,is_blocked
on public.taxi_drivers for each row
execute function public.taxi_driver_guard_online_verification();

commit;