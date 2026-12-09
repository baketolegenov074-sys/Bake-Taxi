-- 043_align_owner_tariff_rpc_with_approved_vehicle_policy
CREATE OR REPLACE FUNCTION public.taxi_owner_set_driver_tariffs(
  p_driver_id uuid,
  p_vehicle_category text,
  p_allowed_tariffs text[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_tariffs text[];
  v_year integer;
  v_services text[];
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Нет прав владельца' USING errcode = '42501';
  END IF;

  IF p_driver_id IS NULL
     OR p_vehicle_category NOT IN ('passenger','tow_truck')
     OR p_allowed_tariffs IS NULL
     OR cardinality(p_allowed_tariffs)=0
     OR array_position(p_allowed_tariffs,NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'Некорректная категория автомобиля или список тарифов'
      USING errcode = '22023';
  END IF;

  SELECT ARRAY(
    SELECT DISTINCT CASE WHEN x='economy' THEN 'econom' ELSE x END
      FROM unnest(p_allowed_tariffs) AS x
     ORDER BY 1
  ) INTO v_tariffs;

  IF p_vehicle_category='passenger' AND 'tow_truck'=ANY(v_tariffs) THEN
    RAISE EXCEPTION 'Легковому автомобилю нельзя назначить тариф эвакуатора'
      USING errcode = '22023';
  END IF;
  IF p_vehicle_category='tow_truck' AND NOT(v_tariffs <@ ARRAY['tow_truck']::text[]) THEN
    RAISE EXCEPTION 'Эвакуатору разрешён только тариф эвакуатора'
      USING errcode = '22023';
  END IF;

  SELECT d.vehicle_year INTO v_year
    FROM public.taxi_drivers d
   WHERE d.user_id=p_driver_id
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Водитель не найден' USING errcode='P0002'; END IF;

  IF v_year IS NULL OR EXISTS (
    SELECT 1 FROM unnest(v_tariffs) AS s(tariff_id)
    LEFT JOIN public.taxi_service_tariffs t ON t.id=s.tariff_id
    WHERE t.id IS NULL OR NOT t.is_enabled OR v_year<t.min_vehicle_year
  ) THEN
    RAISE EXCEPTION 'Автомобиль не проходит ограничения по году или тариф выключен'
      USING errcode='22023';
  END IF;

  SELECT ARRAY(SELECT DISTINCT t.service FROM public.taxi_service_tariffs t
    WHERE t.id=ANY(v_tariffs) ORDER BY t.service) INTO v_services;

  UPDATE public.taxi_drivers
     SET vehicle_category=p_vehicle_category,
         allowed_tariffs=v_tariffs,
         active_tariffs=v_tariffs,
         services=v_services,
         is_online=false,
         updated_at=now()
   WHERE user_id=p_driver_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid,text,text[]) TO authenticated;
