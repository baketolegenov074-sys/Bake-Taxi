-- 032: configure shared-seat booking independently for each intercity route.
begin;

alter table public.intercity_routes
  add column if not exists allow_shared boolean not null default true;

-- Keep the existing PIN-guarded owner workflow while persisting allow_shared.
create or replace function public.taxi_owner_upsert_intercity_route(
  p_pin text,
  p_id uuid,
  p_from_city text,
  p_to_city text,
  p_seat_price_kzt integer,
  p_full_salon_price_kzt integer,
  p_is_active boolean,
  p_sort_order integer,
  p_allow_shared boolean
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_from_city is null or p_to_city is null
     or char_length(trim(p_from_city)) not between 2 and 100
     or char_length(trim(p_to_city)) not between 2 and 100
     or lower(trim(p_from_city)) = lower(trim(p_to_city)) then
    raise exception 'Укажите корректные города отправления и назначения';
  end if;
  if p_seat_price_kzt is null or p_seat_price_kzt not between 1 and 5000000
     or p_full_salon_price_kzt is null or p_full_salon_price_kzt not between 1 and 5000000 then
    raise exception 'Укажите корректные цены в тенге';
  end if;
  if p_sort_order is null or p_sort_order not between 0 and 100000 then
    raise exception 'Некорректный порядок маршрута';
  end if;
  if exists (
    select 1 from public.intercity_routes r
    where lower(trim(r.from_city)) = lower(trim(p_from_city))
      and lower(trim(r.to_city)) = lower(trim(p_to_city))
      and (p_id is null or r.id <> p_id)
  ) then
    raise exception 'Такое направление уже существует';
  end if;

  if p_id is null then
    insert into public.intercity_routes
      (from_city, to_city, seat_price_kzt, full_salon_price_kzt,
       is_active, sort_order, allow_shared)
    values
      (trim(p_from_city), trim(p_to_city), p_seat_price_kzt, p_full_salon_price_kzt,
       p_is_active, p_sort_order, coalesce(p_allow_shared, true))
    returning id into v_id;
  else
    update public.intercity_routes
       set from_city = trim(p_from_city),
           to_city = trim(p_to_city),
           seat_price_kzt = p_seat_price_kzt,
           full_salon_price_kzt = p_full_salon_price_kzt,
           is_active = p_is_active,
           sort_order = p_sort_order,
           allow_shared = coalesce(p_allow_shared, true),
           updated_at = now()
     where id = p_id
     returning id into v_id;
    if v_id is null then
      raise exception 'Маршрут не найден';
    end if;
  end if;
  return v_id;
end;
$$;

revoke all on function public.taxi_owner_upsert_intercity_route(text,uuid,text,text,integer,integer,boolean,integer,boolean) from public, anon;
grant execute on function public.taxi_owner_upsert_intercity_route(text,uuid,text,text,integer,integer,boolean,integer,boolean) to authenticated;

-- Remove the obsolete overload without allow_shared.
drop function if exists public.taxi_owner_upsert_intercity_route(text, uuid, text, text, integer, integer, boolean, integer);

commit;
