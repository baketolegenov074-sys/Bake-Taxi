-- 026: keep every non-owner new driver pending and list only complete photo submissions.
begin;

update public.taxi_drivers
set verification_status='pending',
    approval_status='pending',
    is_online=false,
    updated_at=now()
where user_id <> '6c14fe09-a55c-475b-9086-175bd4118433'::uuid
  and verification_status='draft'
  and approval_status='pending';

create or replace function public.taxi_owner_list_driver_documents()
returns setof jsonb
language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id=auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode='42501';
  end if;

  return query
  select jsonb_build_object(
    'user_id',d.user_id,
    'driver_name',d.driver_name,
    'driver_phone',d.driver_phone,
    'vehicle_plate',d.vehicle_plate,
    'verification_status',d.verification_status,
    'rejection_reason',d.rejection_reason,
    'driver_license_front_url',d.driver_license_front_url,
    'car_reg_front_url',d.car_reg_front_url,
    'car_photo_url',d.car_photo_url,
    'updated_at',d.updated_at
  )
  from public.taxi_drivers d
  where d.verification_status in ('pending','approved')
    and nullif(d.driver_license_front_url,'') is not null
    and nullif(d.car_reg_front_url,'') is not null
    and nullif(d.car_photo_url,'') is not null
  order by case d.verification_status when 'pending' then 0 else 1 end,d.updated_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_driver_documents() from public,anon;
grant execute on function public.taxi_owner_list_driver_documents() to authenticated;

commit;