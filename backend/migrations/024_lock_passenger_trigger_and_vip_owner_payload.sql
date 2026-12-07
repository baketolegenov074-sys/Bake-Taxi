-- 024: Preserve owner driver metadata and lock trigger-only function execution.
begin;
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
    'is_online',d.is_online,'is_blocked',d.is_blocked,'vip_priority',d.vip_priority,
    'balance_kzt',d.balance_kzt,'priority_score',d.priority_score,'cancels_today',d.cancels_today,
    'driver_name',coalesce(d.driver_name,u.raw_user_meta_data->>'full_name',u.raw_user_meta_data->>'name'),
    'driver_phone',coalesce(d.driver_phone,u.phone,u.raw_user_meta_data->>'phone'),
    'vehicle_make',coalesce(d.vehicle_make,u.raw_user_meta_data->>'vehicle_make'),
    'vehicle_color',coalesce(d.vehicle_color,u.raw_user_meta_data->>'vehicle_color'),
    'vehicle_plate',coalesce(d.vehicle_plate,u.raw_user_meta_data->>'vehicle_plate'),
    'driver_photo_url',coalesce(d.driver_photo_url,u.raw_user_meta_data->>'driver_photo_url'),
    'documents',case when jsonb_array_length(d.documents)>0 then d.documents else coalesce(u.raw_user_meta_data->'documents','[]'::jsonb) end,
    'location_lat',d.location_lat,'location_lon',d.location_lon,
    'location_bearing',d.location_bearing,'location_updated_at',d.location_updated_at
  )
  from public.taxi_drivers d left join auth.users u on u.id=d.user_id
  order by d.updated_at desc;
end;
$$;
revoke all on function public.taxi_owner_list_drivers() from public,anon;
grant execute on function public.taxi_owner_list_drivers() to authenticated;
revoke all on function public.taxi_passenger_count_order() from public,anon,authenticated;
revoke all on function public.taxi_passenger_complete_trip_count() from public,anon,authenticated;
commit;
