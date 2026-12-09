-- 042_hold_driver_offline_during_vehicle_review
-- A pending replacement vehicle suspends new dispatch until the owner decides.
CREATE OR REPLACE FUNCTION public.taxi_driver_guard_online_verification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NEW.is_online AND (
    NEW.verification_status <> 'approved'
    OR NEW.approval_status <> 'approved'
    OR COALESCE(NEW.is_blocked, false)
  ) THEN
    RAISE EXCEPTION 'Документы водителя не одобрены или доступ заблокирован'
      USING errcode = '42501';
  END IF;

  IF NEW.is_online AND EXISTS (
    SELECT 1
      FROM public.taxi_driver_vehicle_applications a
     WHERE a.driver_id = NEW.user_id
       AND a.status = 'pending'
  ) THEN
    RAISE EXCEPTION 'Новая машина ожидает одобрения владельца. До решения выход на линию закрыт.'
      USING errcode = '42501';
  END IF;

  IF NEW.is_online AND (
    NEW.vehicle_year IS NULL
    OR cardinality(NEW.allowed_tariffs) = 0
    OR NOT EXISTS (
      SELECT 1 FROM public.taxi_service_tariffs t
       WHERE t.id = ANY(NEW.allowed_tariffs)
         AND t.is_enabled
         AND NEW.vehicle_year >= t.min_vehicle_year
    )
  ) THEN
    RAISE EXCEPTION 'Автомобиль не одобрен или не подходит ни под один включённый тариф'
      USING errcode = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.taxi_driver_submit_vehicle_application(
 p_vehicle_make text,p_vehicle_color text,p_vehicle_plate text,p_vehicle_year integer,p_vehicle_category text,
 p_driver_license_front_url text,p_car_reg_front_url text,p_car_photo_url text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_driver_id uuid:=auth.uid(); v_application_id uuid;
BEGIN
 IF v_driver_id IS NULL THEN RAISE EXCEPTION 'Требуется активная сессия водителя' USING errcode='42501'; END IF;
 IF nullif(btrim(p_vehicle_make),'') IS NULL OR nullif(btrim(p_vehicle_color),'') IS NULL
    OR nullif(btrim(p_vehicle_plate),'') IS NULL OR p_vehicle_year NOT BETWEEN 1900 AND 2100
    OR p_vehicle_category NOT IN ('passenger','tow_truck') THEN
   RAISE EXCEPTION 'Заполните марку, цвет, госномер, год и категорию автомобиля' USING errcode='22023';
 END IF;
 IF nullif(p_driver_license_front_url,'') IS NULL OR nullif(p_car_reg_front_url,'') IS NULL
    OR nullif(p_car_photo_url,'') IS NULL
    OR left(p_driver_license_front_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/'
    OR left(p_car_reg_front_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/'
    OR left(p_car_photo_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/' THEN
   RAISE EXCEPTION 'Загрузите три фотографии документов из своего профиля' USING errcode='22023';
 END IF;
 IF EXISTS (
   SELECT 1 FROM public.taxi_orders o
    WHERE o.driver_id=v_driver_id
      AND o.status IN ('accepted','driverArriving','arrived','inProgress','reserved')
 ) THEN
   RAISE EXCEPTION 'Сначала завершите текущий заказ, затем меняйте автомобиль' USING errcode='23505';
 END IF;
 INSERT INTO public.taxi_drivers(user_id,approval_status,verification_status,is_online,services)
 VALUES(v_driver_id,'pending','pending',false,ARRAY[]::text[]) ON CONFLICT(user_id) DO NOTHING;
 IF EXISTS(SELECT 1 FROM public.taxi_driver_vehicle_applications WHERE driver_id=v_driver_id AND status='pending') THEN
   RAISE EXCEPTION 'Заявка на автомобиль уже ожидает проверки' USING errcode='23505';
 END IF;
 INSERT INTO public.taxi_driver_vehicle_applications(driver_id,vehicle_make,vehicle_color,vehicle_plate,vehicle_year,vehicle_category,
   driver_license_front_url,car_reg_front_url,car_photo_url)
 VALUES(v_driver_id,btrim(p_vehicle_make),btrim(p_vehicle_color),upper(btrim(p_vehicle_plate)),p_vehicle_year,p_vehicle_category,
   p_driver_license_front_url,p_car_reg_front_url,p_car_photo_url) RETURNING id INTO v_application_id;
 UPDATE public.taxi_drivers SET is_online=false,updated_at=now() WHERE user_id=v_driver_id;
 RETURN v_application_id;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_order_guard_driver_tariff_eligibility()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_year integer; v_category text; v_allowed text[]; v_tariff text; v_class text;
BEGIN
 IF NEW.driver_id IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id AND NEW.status IS NOT DISTINCT FROM OLD.status THEN RETURN NEW; END IF;
 SELECT d.vehicle_year,d.vehicle_category,d.allowed_tariffs INTO v_year,v_category,v_allowed
 FROM public.taxi_drivers d WHERE d.user_id=NEW.driver_id AND d.approval_status='approved'
  AND d.verification_status='approved' AND NOT d.is_blocked
  AND NOT EXISTS(SELECT 1 FROM public.taxi_driver_vehicle_applications a WHERE a.driver_id=d.user_id AND a.status='pending');
 IF NOT FOUND THEN RAISE EXCEPTION 'Водитель не прошёл проверку автомобиля, документов или ожидает одобрения новой машины' USING errcode='42501'; END IF;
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
 IF v_category='tow_truck' AND v_tariff<>'tow_truck' THEN RAISE EXCEPTION 'Эвакуатор не допускается к этому заказу' USING errcode='42501'; END IF;
 IF v_category='passenger' AND v_tariff='tow_truck' THEN RAISE EXCEPTION 'Легковой автомобиль не допущен к эвакуатору' USING errcode='42501'; END IF;
 IF NOT(v_tariff=ANY(v_allowed)) OR v_year IS NULL OR NOT EXISTS(
  SELECT 1 FROM public.taxi_service_tariffs t WHERE t.id=v_tariff AND t.is_enabled AND v_year>=t.min_vehicle_year) THEN
  RAISE EXCEPTION 'Автомобиль водителя не допущен к тарифу %',v_tariff USING errcode='42501';
 END IF;
 RETURN NEW;
END; $function$;

REVOKE ALL ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_driver_guard_online_verification() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.taxi_order_guard_driver_tariff_eligibility() FROM PUBLIC,anon,authenticated;
