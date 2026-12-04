create or replace function public.taxi_update_driver_presence_location(
  p_is_online boolean,
  p_driver_lat double precision,
  p_driver_lon double precision,
  p_driver_bearing double precision
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_balance bigint;
  v_minimum bigint;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  if p_is_online is null then
    raise exception 'Не указан статус водителя';
  end if;

  if p_is_online then
    if p_driver_lat is null or p_driver_lat not between -90 and 90
      or p_driver_lon is null or p_driver_lon not between -180 and 180
      or (p_driver_bearing is not null and p_driver_bearing not between 0 and 360) then
      raise exception 'Некорректные координаты водителя' using errcode = '22023';
    end if;

    select d.balance_kzt, coalesce(s.minimum_driver_balance_kzt, 0)
      into v_balance, v_minimum
      from public.taxi_drivers d
      left join public.park_settings s on s.id = 1
     where d.user_id = v_user_id
       and d.approval_status = 'approved'
       and not d.is_blocked
     for update of d;

    if not found then
      raise exception 'Водитель не одобрен или заблокирован' using errcode = '42501';
    end if;

    if v_balance < v_minimum then
      raise exception 'Недостаточный баланс для выхода на линию. Минимум: % ₸', v_minimum
        using errcode = '42501';
    end if;
  end if;

  update public.taxi_drivers
     set is_online = p_is_online,
         location_lat = case when p_is_online then p_driver_lat else null end,
         location_lon = case when p_is_online then p_driver_lon else null end,
         location_bearing = case when p_is_online then p_driver_bearing else null end,
         location_updated_at = case when p_is_online then now() else null end,
         updated_at = now()
   where user_id = v_user_id
     and approval_status = 'approved'
     and not is_blocked;

  if not found then
    raise exception 'Водитель не одобрен или заблокирован' using errcode = '42501';
  end if;
end;
$function$;