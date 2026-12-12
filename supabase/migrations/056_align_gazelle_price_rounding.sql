-- Keep the displayed passenger estimate and database price in sync (round up to 50 KZT).
create or replace function public.taxi_apply_gazelle_tariff_to_order()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_tariff public.taxi_gazelle_tariffs%rowtype;
  v_price numeric;
begin
  if new.service <> 'freight' then return new; end if;
  select * into v_tariff from public.taxi_gazelle_tariffs
   where title=new.vehicle_class and is_enabled=true;
  if not found then
    raise exception 'Выбранный тариф Газели отключён или не найден' using errcode='22023';
  end if;
  if new.cargo_weight_kg is null or new.cargo_volume_m3 is null or new.route_distance_km is null
     or new.cargo_weight_kg<=0 or new.cargo_volume_m3<=0 or new.route_distance_km<=0 then
    raise exception 'Укажите вес, объём и маршрут груза' using errcode='22023';
  end if;
  if new.cargo_weight_kg>v_tariff.max_weight_kg or new.cargo_volume_m3>v_tariff.max_volume_m3 then
    raise exception 'Груз превышает ограничения тарифа %',v_tariff.title using errcode='22023';
  end if;
  v_price := (v_tariff.base_price_kzt + new.route_distance_km*v_tariff.per_km_kzt)
             * v_tariff.weight_coefficient * v_tariff.volume_coefficient;
  new.price_kzt := greatest(0,(ceil(v_price/50)*50)::integer);
  new.tariff_snapshot := jsonb_build_object(
    'code',v_tariff.code,'title',v_tariff.title,'max_weight_kg',v_tariff.max_weight_kg,
    'max_volume_m3',v_tariff.max_volume_m3,'base_price_kzt',v_tariff.base_price_kzt,
    'per_km_kzt',v_tariff.per_km_kzt,'weight_coefficient',v_tariff.weight_coefficient,
    'volume_coefficient',v_tariff.volume_coefficient,'version',v_tariff.version,
    'calculated_distance_km',new.route_distance_km,'cargo_weight_kg',new.cargo_weight_kg,
    'cargo_volume_m3',new.cargo_volume_m3);
  return new;
end;
$$;
revoke all on function public.taxi_apply_gazelle_tariff_to_order() from public,anon,authenticated;
