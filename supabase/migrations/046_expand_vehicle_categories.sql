-- 046_expand_vehicle_categories
-- Separate vehicle type from service tariff; preserve existing driver and order records.

ALTER TABLE public.taxi_drivers DROP CONSTRAINT IF EXISTS taxi_drivers_vehicle_category_check;
ALTER TABLE public.taxi_drivers ADD CONSTRAINT taxi_drivers_vehicle_category_check
  CHECK (vehicle_category IN ('passenger','minivan','cargo','moped','tow_truck'));

ALTER TABLE public.taxi_driver_vehicle_applications DROP CONSTRAINT IF EXISTS taxi_driver_vehicle_applications_vehicle_category_check;
ALTER TABLE public.taxi_driver_vehicle_applications ADD CONSTRAINT taxi_driver_vehicle_applications_vehicle_category_check
  CHECK (vehicle_category IN ('passenger','minivan','cargo','moped','tow_truck'));

ALTER TABLE public.taxi_drivers DROP CONSTRAINT IF EXISTS taxi_drivers_allowed_tariffs_check;
ALTER TABLE public.taxi_drivers ADD CONSTRAINT taxi_drivers_allowed_tariffs_check
  CHECK (
    allowed_tariffs <@ ARRAY['econom','comfort','comfort_plus','minivan','sober_driver','delivery','moped_courier','freight','intercity','tow_truck','mobile_tire']::text[]
    AND CASE vehicle_category
      WHEN 'passenger' THEN allowed_tariffs <@ ARRAY['econom','comfort','comfort_plus','minivan','sober_driver','delivery','intercity','freight','mobile_tire']::text[]
      WHEN 'minivan' THEN allowed_tariffs <@ ARRAY['minivan','delivery','intercity']::text[]
      WHEN 'cargo' THEN allowed_tariffs <@ ARRAY['freight','delivery']::text[]
      WHEN 'moped' THEN allowed_tariffs <@ ARRAY['moped_courier','delivery']::text[]
      WHEN 'tow_truck' THEN allowed_tariffs <@ ARRAY['tow_truck']::text[]
      ELSE false
    END
  );

CREATE OR REPLACE FUNCTION public.taxi_owner_approve_vehicle_application(
 p_application_id uuid,p_vehicle_category text,p_allowed_tariffs text[]
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_app public.taxi_driver_vehicle_applications%ROWTYPE; v_tariffs text[]; v_services text[];
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 SELECT * INTO v_app FROM public.taxi_driver_vehicle_applications WHERE id=p_application_id FOR UPDATE;
 IF NOT FOUND OR v_app.status<>'pending' THEN RAISE EXCEPTION 'Заявка не найдена или уже рассмотрена' USING errcode='P0002'; END IF;
 IF p_vehicle_category NOT IN ('passenger','minivan','cargo','moped','tow_truck')
    OR p_allowed_tariffs IS NULL OR cardinality(p_allowed_tariffs)=0
    OR array_position(p_allowed_tariffs,NULL) IS NOT NULL THEN
   RAISE EXCEPTION 'Выберите тип транспорта и хотя бы один подходящий тариф' USING errcode='22023';
 END IF;
 SELECT ARRAY(SELECT DISTINCT x FROM unnest(p_allowed_tariffs) x ORDER BY x) INTO v_tariffs;
 IF EXISTS (
   SELECT 1 FROM unnest(v_tariffs) x
   LEFT JOIN public.taxi_service_tariffs t ON t.id=x
   WHERE t.id IS NULL OR NOT t.is_enabled OR v_app.vehicle_year<t.min_vehicle_year
 ) THEN RAISE EXCEPTION 'Тариф выключен или автомобиль не проходит ограничение по году' USING errcode='22023'; END IF;
 IF NOT (
   (p_vehicle_category='passenger' AND v_tariffs <@ ARRAY['econom','comfort','comfort_plus','sober_driver','delivery','intercity','mobile_tire']::text[])
   OR (p_vehicle_category='minivan' AND v_tariffs <@ ARRAY['minivan','delivery','intercity']::text[])
   OR (p_vehicle_category='cargo' AND v_tariffs <@ ARRAY['freight','delivery']::text[])
   OR (p_vehicle_category='moped' AND v_tariffs <@ ARRAY['moped_courier','delivery']::text[])
   OR (p_vehicle_category='tow_truck' AND v_tariffs <@ ARRAY['tow_truck']::text[])
 ) THEN RAISE EXCEPTION 'Выбранные тарифы не подходят типу транспорта' USING errcode='22023'; END IF;
 SELECT ARRAY(SELECT DISTINCT t.service FROM public.taxi_service_tariffs t WHERE t.id=ANY(v_tariffs) ORDER BY t.service) INTO v_services;
 UPDATE public.taxi_drivers SET vehicle_make=v_app.vehicle_make,vehicle_color=v_app.vehicle_color,
  vehicle_plate=v_app.vehicle_plate,vehicle_year=v_app.vehicle_year,vehicle_category=p_vehicle_category,
  allowed_tariffs=v_tariffs,active_tariffs=v_tariffs,services=v_services,
  driver_license_front_url=v_app.driver_license_front_url,car_reg_front_url=v_app.car_reg_front_url,
  car_photo_url=v_app.car_photo_url,approval_status='approved',verification_status='approved',
  rejection_reason=NULL,is_online=false,updated_at=now() WHERE user_id=v_app.driver_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Профиль водителя не найден' USING errcode='P0002'; END IF;
 UPDATE public.taxi_driver_vehicle_applications SET status='approved',reviewed_by=auth.uid(),
  reviewed_at=now(),updated_at=now(),rejection_reason=NULL WHERE id=v_app.id;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_owner_set_driver_tariffs(
 p_driver_id uuid,p_vehicle_category text,p_allowed_tariffs text[]
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_tariffs text[]; v_year integer; v_services text[];
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
  RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 IF p_driver_id IS NULL OR p_vehicle_category NOT IN ('passenger','minivan','cargo','moped','tow_truck')
    OR p_allowed_tariffs IS NULL OR cardinality(p_allowed_tariffs)=0
    OR array_position(p_allowed_tariffs,NULL) IS NOT NULL THEN
  RAISE EXCEPTION 'Некорректный тип транспорта или список тарифов' USING errcode='22023';
 END IF;
 SELECT ARRAY(SELECT DISTINCT x FROM unnest(p_allowed_tariffs) x ORDER BY x) INTO v_tariffs;
 SELECT vehicle_year INTO v_year FROM public.taxi_drivers WHERE user_id=p_driver_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Водитель не найден' USING errcode='P0002'; END IF;
 IF NOT (
   (p_vehicle_category='passenger' AND v_tariffs <@ ARRAY['econom','comfort','comfort_plus','sober_driver','delivery','intercity','mobile_tire']::text[])
   OR (p_vehicle_category='minivan' AND v_tariffs <@ ARRAY['minivan','delivery','intercity']::text[])
   OR (p_vehicle_category='cargo' AND v_tariffs <@ ARRAY['freight','delivery']::text[])
   OR (p_vehicle_category='moped' AND v_tariffs <@ ARRAY['moped_courier','delivery']::text[])
   OR (p_vehicle_category='tow_truck' AND v_tariffs <@ ARRAY['tow_truck']::text[])
 ) THEN RAISE EXCEPTION 'Выбранные тарифы не подходят типу транспорта' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(v_tariffs) x LEFT JOIN public.taxi_service_tariffs t ON t.id=x
   WHERE t.id IS NULL OR NOT t.is_enabled OR v_year IS NULL OR v_year<t.min_vehicle_year) THEN
  RAISE EXCEPTION 'Автомобиль не проходит ограничения по году или тариф выключен' USING errcode='22023';
 END IF;
 SELECT ARRAY(SELECT DISTINCT t.service FROM public.taxi_service_tariffs t WHERE t.id=ANY(v_tariffs) ORDER BY t.service) INTO v_services;
 UPDATE public.taxi_drivers SET vehicle_category=p_vehicle_category,allowed_tariffs=v_tariffs,
  active_tariffs=v_tariffs,services=v_services,is_online=false,updated_at=now() WHERE user_id=p_driver_id;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_order_guard_driver_tariff_eligibility()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_year integer; v_allowed text[]; v_category text; v_tariff text; v_class text;
BEGIN
 IF NEW.driver_id IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id
    AND NEW.status IS NOT DISTINCT FROM OLD.status THEN RETURN NEW; END IF;
 SELECT d.vehicle_year,d.allowed_tariffs,d.vehicle_category INTO v_year,v_allowed,v_category
 FROM public.taxi_drivers d WHERE d.user_id=NEW.driver_id
  AND d.approval_status='approved' AND d.verification_status='approved' AND NOT COALESCE(d.is_blocked,false);
 IF NOT FOUND THEN RAISE EXCEPTION 'Водитель не прошёл проверку автомобиля и документов' USING errcode='42501'; END IF;
 v_class:=regexp_replace(lower(coalesce(NEW.vehicle_class,'')),'[^[:alnum:]+а-яё]','','g');
 v_tariff:=CASE NEW.service
  WHEN 'cityTaxi' THEN CASE
   WHEN v_class LIKE '%трезв%' OR v_class LIKE '%sober%' THEN 'sober_driver'
   WHEN v_class LIKE '%мини%' OR v_class LIKE '%minivan%' THEN 'minivan'
   WHEN v_class LIKE '%comfortplus%' OR v_class LIKE '%комфорт+%' OR v_class LIKE '%business%' OR v_class LIKE '%бизнес%' THEN 'comfort_plus'
   WHEN v_class LIKE '%comfort%' OR v_class LIKE '%комфорт%' THEN 'comfort' ELSE 'econom' END
  WHEN 'intercity' THEN 'intercity'
  WHEN 'parcel' THEN CASE WHEN v_class LIKE '%мопед%' OR v_class LIKE '%moped%' THEN 'moped_courier' ELSE 'delivery' END
  WHEN 'freight' THEN 'freight' WHEN 'towTruck' THEN 'tow_truck' WHEN 'mobileTire' THEN 'mobile_tire' ELSE NULL END;
 IF v_tariff IS NULL THEN RETURN NEW; END IF;
 IF NOT(v_tariff=ANY(v_allowed)) OR NOT (\n  (v_category='passenger' AND v_tariff IN ('econom','comfort','comfort_plus','sober_driver','delivery','intercity','mobile_tire')) OR\n  (v_category='minivan' AND v_tariff IN ('minivan','delivery','intercity')) OR\n  (v_category='cargo' AND v_tariff IN ('freight','delivery')) OR\n  (v_category='moped' AND v_tariff IN ('moped_courier','delivery')) OR\n  (v_category='tow_truck' AND v_tariff='tow_truck')\n ) OR v_year IS NULL OR NOT EXISTS(
  SELECT 1 FROM public.taxi_service_tariffs t WHERE t.id=v_tariff AND t.is_enabled AND v_year>=t.min_vehicle_year
 ) THEN RAISE EXCEPTION 'Тип транспорта или год выпуска не допускает тариф %',v_tariff USING errcode='42501'; END IF;
 RETURN NEW;
END; $function$;

REVOKE ALL ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid,text,text[]) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_order_guard_driver_tariff_eligibility() FROM PUBLIC,anon,authenticated;
