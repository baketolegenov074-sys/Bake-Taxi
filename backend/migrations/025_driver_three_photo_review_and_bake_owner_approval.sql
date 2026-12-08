-- 025: three-photo driver verification and explicit owner-account approval.
begin;
create or replace function public.taxi_driver_submit_documents(
  p_driver_license_front_url text,p_car_reg_front_url text,p_car_photo_url text
) returns text language plpgsql security definer set search_path=''
as $$
declare v_uid uuid := auth.uid();
declare v_path text;
begin
  if v_uid is null or not exists(select 1 from public.taxi_drivers d where d.user_id=v_uid) then
    raise exception 'Профиль водителя не найден' using errcode='42501';
  end if;
  foreach v_path in array array[p_driver_license_front_url,p_car_reg_front_url,p_car_photo_url] loop
    if v_path is null or v_path !~ ('^'||v_uid::text||'/[A-Za-z0-9_.-]+$')
       or not exists(select 1 from storage.objects o where o.bucket_id='driver-docs' and o.name=v_path) then
      raise exception 'Загрузите все три фотографии в защищённое хранилище';
    end if;
  end loop;
  update public.taxi_drivers
  set driver_license_front_url=p_driver_license_front_url,
      car_reg_front_url=p_car_reg_front_url,car_photo_url=p_car_photo_url,
      verification_status='pending',rejection_reason=null,approval_status='pending',
      is_online=false,updated_at=now()
  where user_id=v_uid;
  return 'pending';
end;
$$;
revoke all on function public.taxi_driver_submit_documents(text,text,text) from public,anon;
grant execute on function public.taxi_driver_submit_documents(text,text,text) to authenticated;

create or replace function public.taxi_owner_list_driver_documents()
returns setof jsonb language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists(select 1 from public.taxi_admins a where a.user_id=auth.uid()) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;
  return query
  select jsonb_build_object(
    'user_id',d.user_id,'driver_name',d.driver_name,'driver_phone',d.driver_phone,
    'vehicle_plate',d.vehicle_plate,'verification_status',d.verification_status,
    'rejection_reason',d.rejection_reason,'driver_license_front_url',d.driver_license_front_url,
    'car_reg_front_url',d.car_reg_front_url,'car_photo_url',d.car_photo_url,'updated_at',d.updated_at
  )
  from public.taxi_drivers d where d.verification_status in ('pending','approved')
  order by case d.verification_status when 'pending' then 0 else 1 end,d.updated_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_driver_documents() from public,anon;
grant execute on function public.taxi_owner_list_driver_documents() to authenticated;

create or replace function public.taxi_owner_approve_driver_documents(p_pin text,p_driver_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  update public.taxi_drivers
  set verification_status='approved',approval_status='approved',rejection_reason=null,updated_at=now()
  where user_id=p_driver_id
    and nullif(driver_license_front_url,'') is not null
    and nullif(car_reg_front_url,'') is not null
    and nullif(car_photo_url,'') is not null;
  if not found then raise exception 'Водитель не найден или комплект из трёх фотографий неполный'; end if;
end;
$$;
revoke all on function public.taxi_owner_approve_driver_documents(text,uuid) from public,anon;
grant execute on function public.taxi_owner_approve_driver_documents(text,uuid) to authenticated;

create or replace function public.taxi_owner_reject_driver_documents(p_pin text,p_driver_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_reason is null or char_length(trim(p_reason)) not between 1 and 1000 then raise exception 'Укажите причину отклонения'; end if;
  update public.taxi_drivers
  set verification_status='rejected',approval_status='pending',rejection_reason=trim(p_reason),is_online=false,updated_at=now()
  where user_id=p_driver_id;
  if not found then raise exception 'Водитель не найден'; end if;
end;
$$;
revoke all on function public.taxi_owner_reject_driver_documents(text,uuid,text) from public,anon;
grant execute on function public.taxi_owner_reject_driver_documents(text,uuid,text) to authenticated;

-- Explicit approval for the owner account only; online mode remains off until the owner enables it.
do $$
begin
  update public.taxi_drivers
  set approval_status='approved',verification_status='approved',rejection_reason=null,is_online=false,updated_at=now()
  where user_id='6c14fe09-a55c-475b-9086-175bd4118433'::uuid and not is_blocked;
  if not found then raise exception 'Аккаунт bake не найден или заблокирован; одобрение отменено'; end if;
end;
$$;
commit;
