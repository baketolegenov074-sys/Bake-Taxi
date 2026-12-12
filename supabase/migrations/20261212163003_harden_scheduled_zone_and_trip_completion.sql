-- Zone assignment from GeoJSON polygons and trip completion after terminal failure.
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
create or replace function public.scheduled_admin_assign_parcel_zone(p_pin text,p_parcel_id uuid,p_zone_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare city uuid;
begin
 perform public.taxi_owner_assert_pin(p_pin);
 select city_id into city from public.scheduled_zones where id=p_zone_id and is_enabled;
 if not found then raise exception 'Геозона не найдена или выключена'; end if;
 update public.scheduled_parcels set zone_id=p_zone_id,updated_at=now()
 where id=p_parcel_id and destination_city_id=city and status in ('awaiting_collection','collection_day','prepared');
 if not found then raise exception 'Посылка уже назначена в рейс или относится к другому городу'; end if;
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
revoke all on function public.scheduled_admin_assign_parcel_zone(text,uuid,uuid) from public,anon;
grant execute on function public.scheduled_admin_assign_parcel_zone(text,uuid,uuid) to authenticated;
