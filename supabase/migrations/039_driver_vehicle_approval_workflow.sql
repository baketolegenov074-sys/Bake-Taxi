-- 039_driver_vehicle_approval_workflow
-- Owner-controlled vehicle applications and server-side tariff eligibility.

ALTER TABLE public.taxi_drivers DROP CONSTRAINT IF EXISTS taxi_drivers_allowed_tariffs_check;

UPDATE public.taxi_drivers
SET allowed_tariffs = ARRAY(
  SELECT DISTINCT CASE WHEN x = 'economy' THEN 'econom' ELSE x END
  FROM unnest(allowed_tariffs) AS x ORDER BY 1
),
active_tariffs = ARRAY(
  SELECT DISTINCT CASE WHEN x = 'economy' THEN 'econom' ELSE x END
  FROM unnest(active_tariffs) AS x
  WHERE (CASE WHEN x = 'economy' THEN 'econom' ELSE x END) = ANY(
    ARRAY(SELECT DISTINCT CASE WHEN a = 'economy' THEN 'econom' ELSE a END FROM unnest(allowed_tariffs) AS a)
  ) ORDER BY 1
);

ALTER TABLE public.taxi_drivers
  ADD CONSTRAINT taxi_drivers_allowed_tariffs_check
  CHECK (
    allowed_tariffs <@ ARRAY['econom','comfort','comfort_plus','minivan','sober_driver','delivery','moped_courier','freight','intercity','tow_truck','mobile_tire']::text[]
    AND ((vehicle_category = 'passenger' AND NOT ('tow_truck' = ANY(allowed_tariffs)))
      OR (vehicle_category = 'tow_truck' AND allowed_tariffs <@ ARRAY['tow_truck']::text[]))
  );
ALTER TABLE public.taxi_drivers DROP CONSTRAINT IF EXISTS taxi_drivers_active_tariffs_within_allowed_check;
ALTER TABLE public.taxi_drivers ADD CONSTRAINT taxi_drivers_active_tariffs_within_allowed_check
  CHECK (active_tariffs <@ allowed_tariffs);

CREATE TABLE IF NOT EXISTS public.taxi_driver_vehicle_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  driver_id uuid NOT NULL REFERENCES public.taxi_drivers(user_id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected')),
  vehicle_make text NOT NULL, vehicle_color text NOT NULL, vehicle_plate text NOT NULL,
  vehicle_year integer NOT NULL CHECK (vehicle_year BETWEEN 1900 AND 2100),
  vehicle_category text NOT NULL DEFAULT 'passenger' CHECK (vehicle_category IN ('passenger','tow_truck')),
  driver_license_front_url text NOT NULL, car_reg_front_url text NOT NULL, car_photo_url text NOT NULL,
  rejection_reason text, reviewed_by uuid, reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS taxi_driver_vehicle_one_pending_idx
  ON public.taxi_driver_vehicle_applications(driver_id) WHERE status='pending';
CREATE INDEX IF NOT EXISTS taxi_driver_vehicle_applications_status_created_idx
  ON public.taxi_driver_vehicle_applications(status,created_at DESC);
ALTER TABLE public.taxi_driver_vehicle_applications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.taxi_driver_vehicle_applications FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.taxi_driver_vehicle_applications TO service_role;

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

CREATE OR REPLACE FUNCTION public.taxi_owner_list_vehicle_applications()
RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 RETURN QUERY SELECT jsonb_build_object(
  'id',a.id,'driver_id',a.driver_id,'status',a.status,'vehicle_make',a.vehicle_make,'vehicle_color',a.vehicle_color,
  'vehicle_plate',a.vehicle_plate,'vehicle_year',a.vehicle_year,'vehicle_category',a.vehicle_category,
  'driver_license_front_url',a.driver_license_front_url,'car_reg_front_url',a.car_reg_front_url,'car_photo_url',a.car_photo_url,
  'rejection_reason',a.rejection_reason,'created_at',a.created_at,'driver_name',d.driver_name,'driver_phone',d.driver_phone,
  'current_vehicle_make',d.vehicle_make,'current_vehicle_color',d.vehicle_color,'current_vehicle_plate',d.vehicle_plate,
  'current_vehicle_year',d.vehicle_year,'current_vehicle_category',d.vehicle_category)
 FROM public.taxi_driver_vehicle_applications a JOIN public.taxi_drivers d ON d.user_id=a.driver_id
 ORDER BY CASE a.status WHEN 'pending' THEN 0 WHEN 'rejected' THEN 1 ELSE 2 END,a.created_at DESC;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_owner_approve_vehicle_application(
 p_application_id uuid,p_vehicle_category text,p_allowed_tariffs text[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_app public.taxi_driver_vehicle_applications%ROWTYPE; v_tariffs text[]; v_services text[];
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 SELECT * INTO v_app FROM public.taxi_driver_vehicle_applications WHERE id=p_application_id FOR UPDATE;
 IF NOT FOUND OR v_app.status<>'pending' THEN RAISE EXCEPTION 'Заявка не найдена или уже рассмотрена' USING errcode='P0002'; END IF;
 IF p_vehicle_category NOT IN ('passenger','tow_truck') OR p_allowed_tariffs IS NULL
    OR cardinality(p_allowed_tariffs)=0 OR array_position(p_allowed_tariffs,NULL) IS NOT NULL THEN
   RAISE EXCEPTION 'Выберите категорию и хотя бы один тариф' USING errcode='22023';
 END IF;
 SELECT ARRAY(SELECT DISTINCT x FROM unnest(p_allowed_tariffs) AS x ORDER BY x) INTO v_tariffs;
 IF p_vehicle_category='tow_truck' AND NOT(v_tariffs <@ ARRAY['tow_truck']::text[]) THEN
   RAISE EXCEPTION 'Эвакуатору разрешён только тариф эвакуатора' USING errcode='22023';
 END IF;
 IF p_vehicle_category='passenger' AND 'tow_truck'=ANY(v_tariffs) THEN
   RAISE EXCEPTION 'Легковому автомобилю нельзя назначить тариф эвакуатора' USING errcode='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM unnest(v_tariffs) AS s(tariff_id)
   LEFT JOIN public.taxi_service_tariffs t ON t.id=s.tariff_id
   WHERE t.id IS NULL OR NOT t.is_enabled OR v_app.vehicle_year<t.min_vehicle_year) THEN
   RAISE EXCEPTION 'Тариф выключен или автомобиль не проходит ограничение по году' USING errcode='22023';
 END IF;
 SELECT ARRAY(SELECT DISTINCT t.service FROM public.taxi_service_tariffs t WHERE t.id=ANY(v_tariffs) ORDER BY t.service)
 INTO v_services;
 UPDATE public.taxi_drivers SET vehicle_make=v_app.vehicle_make,vehicle_color=v_app.vehicle_color,vehicle_plate=v_app.vehicle_plate,
  vehicle_year=v_app.vehicle_year,vehicle_category=p_vehicle_category,allowed_tariffs=v_tariffs,active_tariffs=v_tariffs,
  services=v_services,driver_license_front_url=v_app.driver_license_front_url,car_reg_front_url=v_app.car_reg_front_url,
  car_photo_url=v_app.car_photo_url,approval_status='approved',verification_status='approved',rejection_reason=NULL,
  is_online=false,updated_at=now() WHERE user_id=v_app.driver_id;
 UPDATE public.taxi_driver_vehicle_applications SET status='approved',reviewed_by=auth.uid(),reviewed_at=now(),
  updated_at=now(),rejection_reason=NULL WHERE id=v_app.id;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_owner_reject_vehicle_application(p_application_id uuid,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_app public.taxi_driver_vehicle_applications%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 SELECT * INTO v_app FROM public.taxi_driver_vehicle_applications WHERE id=p_application_id FOR UPDATE;
 IF NOT FOUND OR v_app.status<>'pending' THEN RAISE EXCEPTION 'Заявка не найдена или уже рассмотрена' USING errcode='P0002'; END IF;
 IF nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'Укажите причину отклонения' USING errcode='22023'; END IF;
 UPDATE public.taxi_driver_vehicle_applications SET status='rejected',rejection_reason=btrim(p_reason),
  reviewed_by=auth.uid(),reviewed_at=now(),updated_at=now() WHERE id=v_app.id;
 UPDATE public.taxi_drivers SET is_online=false,updated_at=now() WHERE user_id=v_app.driver_id;
END; $function$;

CREATE OR REPLACE FUNCTION public.taxi_driver_protect_vehicle_tariff_fields()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 IF TG_OP='INSERT' THEN
  IF auth.uid() IS NOT NULL AND auth.uid()=NEW.user_id
    AND NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   NEW.vehicle_category:='passenger'; NEW.allowed_tariffs:=ARRAY['econom']::text[]; NEW.active_tariffs:=ARRAY[]::text[];
  END IF;
 ELSIF NEW.vehicle_category IS DISTINCT FROM OLD.vehicle_category OR NEW.allowed_tariffs IS DISTINCT FROM OLD.allowed_tariffs THEN
  IF auth.uid() IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
   RAISE EXCEPTION 'Категорию и разрешённые тарифы назначает владелец' USING errcode='42501';
  END IF;
 END IF;
 IF NOT(NEW.active_tariffs <@ NEW.allowed_tariffs) THEN
  RAISE EXCEPTION 'Активные тарифы должны входить в список одобренных владельцем' USING errcode='42501';
 END IF;
 RETURN NEW;
END; $function$;
DROP TRIGGER IF EXISTS taxi_driver_protect_vehicle_tariff_fields ON public.taxi_drivers;
CREATE TRIGGER taxi_driver_protect_vehicle_tariff_fields BEFORE INSERT OR UPDATE ON public.taxi_drivers
FOR EACH ROW EXECUTE FUNCTION public.taxi_driver_protect_vehicle_tariff_fields();

CREATE OR REPLACE FUNCTION public.taxi_driver_guard_online_verification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 IF NEW.is_online AND (NEW.verification_status<>'approved' OR NEW.approval_status<>'approved' OR COALESCE(NEW.is_blocked,false)) THEN
  RAISE EXCEPTION 'Документы водителя не одобрены или доступ заблокирован' USING errcode='42501';
 END IF;
 IF NEW.is_online AND (NEW.vehicle_year IS NULL OR cardinality(NEW.allowed_tariffs)=0 OR NOT EXISTS(
  SELECT 1 FROM public.taxi_service_tariffs t WHERE t.id=ANY(NEW.allowed_tariffs) AND t.is_enabled
   AND NEW.vehicle_year>=t.min_vehicle_year)) THEN
  RAISE EXCEPTION 'Автомобиль не одобрен или не подходит ни под один включённый тариф' USING errcode='42501';
 END IF;
 RETURN NEW;
END; $function$;
DROP TRIGGER IF EXISTS taxi_driver_guard_online_verification ON public.taxi_drivers;
CREATE TRIGGER taxi_driver_guard_online_verification
BEFORE INSERT OR UPDATE OF is_online,verification_status,approval_status,is_blocked,vehicle_category,vehicle_year,allowed_tariffs,active_tariffs
ON public.taxi_drivers FOR EACH ROW EXECUTE FUNCTION public.taxi_driver_guard_online_verification();

CREATE OR REPLACE FUNCTION public.taxi_order_guard_driver_tariff_eligibility()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_year integer; v_category text; v_allowed text[]; v_tariff text; v_class text;
BEGIN
 IF NEW.driver_id IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id AND NEW.status IS NOT DISTINCT FROM OLD.status THEN RETURN NEW; END IF;
 SELECT d.vehicle_year,d.vehicle_category,d.allowed_tariffs INTO v_year,v_category,v_allowed
 FROM public.taxi_drivers d WHERE d.user_id=NEW.driver_id AND d.approval_status='approved'
  AND d.verification_status='approved' AND NOT d.is_blocked;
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
 IF v_category='tow_truck' AND v_tariff<>'tow_truck' THEN RAISE EXCEPTION 'Эвакуатор не допускается к этому заказу' USING errcode='42501'; END IF;
 IF v_category='passenger' AND v_tariff='tow_truck' THEN RAISE EXCEPTION 'Легковой автомобиль не допущен к эвакуатору' USING errcode='42501'; END IF;
 IF NOT(v_tariff=ANY(v_allowed)) OR v_year IS NULL OR NOT EXISTS(
  SELECT 1 FROM public.taxi_service_tariffs t WHERE t.id=v_tariff AND t.is_enabled AND v_year>=t.min_vehicle_year) THEN
  RAISE EXCEPTION 'Автомобиль водителя не допущен к тарифу %',v_tariff USING errcode='42501';
 END IF;
 RETURN NEW;
END; $function$;
DROP TRIGGER IF EXISTS taxi_order_guard_driver_tariff_eligibility ON public.taxi_orders;
CREATE TRIGGER taxi_order_guard_driver_tariff_eligibility BEFORE INSERT OR UPDATE OF driver_id,status
ON public.taxi_orders FOR EACH ROW EXECUTE FUNCTION public.taxi_order_guard_driver_tariff_eligibility();

CREATE OR REPLACE FUNCTION public.taxi_owner_list_drivers()
RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()) THEN
  RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;
 RETURN QUERY SELECT jsonb_build_object(
  'user_id',d.user_id,'approval_status',d.approval_status,'verification_status',d.verification_status,
  'services',d.services,'active_tariffs',d.active_tariffs,'allowed_tariffs',d.allowed_tariffs,
  'vehicle_category',d.vehicle_category,'vehicle_year',d.vehicle_year,'is_online',d.is_online,'is_blocked',d.is_blocked,
  'vip_priority',d.vip_priority,'balance_kzt',d.balance_kzt,'priority_score',d.priority_score,'cancels_today',d.cancels_today,
  'driver_name',coalesce(d.driver_name,u.raw_user_meta_data->>'full_name',u.raw_user_meta_data->>'name'),
  'driver_phone',coalesce(d.driver_phone,u.phone,u.raw_user_meta_data->>'phone'),
  'vehicle_make',coalesce(d.vehicle_make,u.raw_user_meta_data->>'vehicle_make'),
  'vehicle_color',coalesce(d.vehicle_color,u.raw_user_meta_data->>'vehicle_color'),
  'vehicle_plate',coalesce(d.vehicle_plate,u.raw_user_meta_data->>'vehicle_plate'),
  'driver_photo_url',coalesce(d.driver_photo_url,u.raw_user_meta_data->>'driver_photo_url'),
  'documents',case when jsonb_array_length(d.documents)>0 then d.documents else coalesce(u.raw_user_meta_data->'documents','[]'::jsonb) end,
  'location_lat',d.location_lat,'location_lon',d.location_lon,'location_bearing',d.location_bearing,'location_updated_at',d.location_updated_at)
 FROM public.taxi_drivers d LEFT JOIN auth.users u ON u.id=d.user_id ORDER BY d.updated_at DESC;
END; $function$;

REVOKE ALL ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_list_vehicle_applications() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_list_vehicle_applications() TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_reject_vehicle_application(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_reject_vehicle_application(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.taxi_driver_protect_vehicle_tariff_fields() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.taxi_driver_guard_online_verification() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.taxi_order_guard_driver_tariff_eligibility() FROM PUBLIC,anon,authenticated;
