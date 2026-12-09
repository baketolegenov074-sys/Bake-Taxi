-- 045_assign_all_eligible_vehicle_tariffs
-- New passenger registrations start with every enabled, year-eligible car tariff.
-- Vehicle applications are approved with the same server-calculated tariff set.

CREATE OR REPLACE FUNCTION public.taxi_driver_protect_vehicle_tariff_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF auth.uid() IS NOT NULL
       AND auth.uid() = NEW.user_id
       AND NOT EXISTS (
         SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
       ) THEN
      NEW.vehicle_category := 'passenger';
      NEW.allowed_tariffs := ARRAY(
        SELECT t.id
          FROM public.taxi_service_tariffs t
         WHERE t.is_enabled = true
           AND NEW.vehicle_year IS NOT NULL
           AND NEW.vehicle_year >= t.min_vehicle_year
           AND t.id NOT IN ('tow_truck', 'moped_courier', 'mobile_tire')
         ORDER BY t.sort_order, t.id
      );
      NEW.active_tariffs := ARRAY[]::text[];
    END IF;
  ELSIF (
    NEW.vehicle_category IS DISTINCT FROM OLD.vehicle_category
    OR NEW.allowed_tariffs IS DISTINCT FROM OLD.allowed_tariffs
  ) THEN
    IF auth.uid() IS NOT NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
       ) THEN
      RAISE EXCEPTION 'Категорию и разрешённые тарифы назначает владелец'
        USING errcode = '42501';
    END IF;
  END IF;

  IF NOT (NEW.active_tariffs <@ NEW.allowed_tariffs) THEN
    RAISE EXCEPTION 'Активные тарифы должны входить в список одобренных владельцем'
      USING errcode = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.taxi_owner_approve_vehicle_application(
 p_application_id uuid,p_vehicle_category text,p_allowed_tariffs text[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
 v_app public.taxi_driver_vehicle_applications%ROWTYPE;
 v_tariffs text[];
 v_services text[];
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(
   SELECT 1 FROM public.taxi_admins a WHERE a.user_id=auth.uid()
 ) THEN
   RAISE EXCEPTION 'Нет прав владельца' USING errcode='42501';
 END IF;

 SELECT * INTO v_app
   FROM public.taxi_driver_vehicle_applications
  WHERE id=p_application_id
  FOR UPDATE;

 IF NOT FOUND OR v_app.status<>'pending' THEN
   RAISE EXCEPTION 'Заявка не найдена или уже рассмотрена' USING errcode='P0002';
 END IF;

 IF p_vehicle_category NOT IN ('passenger','tow_truck') THEN
   RAISE EXCEPTION 'Некорректная категория автомобиля' USING errcode='22023';
 END IF;

 IF p_vehicle_category='tow_truck' THEN
   SELECT ARRAY(SELECT t.id FROM public.taxi_service_tariffs t
     WHERE t.id='tow_truck' AND t.is_enabled
       AND v_app.vehicle_year>=t.min_vehicle_year
     ORDER BY t.id) INTO v_tariffs;
 ELSE
   SELECT ARRAY(SELECT t.id FROM public.taxi_service_tariffs t
     WHERE t.is_enabled
       AND v_app.vehicle_year>=t.min_vehicle_year
       AND t.id NOT IN ('tow_truck','moped_courier','mobile_tire')
     ORDER BY t.sort_order,t.id) INTO v_tariffs;
 END IF;

 IF cardinality(v_tariffs)=0 THEN
   RAISE EXCEPTION 'Нет включённых тарифов, подходящих автомобилю по году и категории'
     USING errcode='22023';
 END IF;

 SELECT ARRAY(SELECT DISTINCT t.service
   FROM public.taxi_service_tariffs t
   WHERE t.id=ANY(v_tariffs)
   ORDER BY t.service) INTO v_services;

 UPDATE public.taxi_drivers
    SET vehicle_make=v_app.vehicle_make,
        vehicle_color=v_app.vehicle_color,
        vehicle_plate=v_app.vehicle_plate,
        vehicle_year=v_app.vehicle_year,
        vehicle_category=p_vehicle_category,
        allowed_tariffs=v_tariffs,
        active_tariffs=v_tariffs,
        services=v_services,
        driver_license_front_url=v_app.driver_license_front_url,
        car_reg_front_url=v_app.car_reg_front_url,
        car_photo_url=v_app.car_photo_url,
        approval_status='approved',
        verification_status='approved',
        rejection_reason=NULL,
        is_online=false,
        updated_at=now()
  WHERE user_id=v_app.driver_id;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'Профиль водителя не найден' USING errcode='P0002';
 END IF;

 UPDATE public.taxi_driver_vehicle_applications
    SET status='approved',reviewed_by=auth.uid(),reviewed_at=now(),
        updated_at=now(),rejection_reason=NULL
  WHERE id=v_app.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.taxi_driver_protect_vehicle_tariff_fields() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_approve_vehicle_application(uuid,text,text[]) TO authenticated,service_role;
