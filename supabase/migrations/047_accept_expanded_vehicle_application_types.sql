-- 047_accept_expanded_vehicle_application_types
CREATE OR REPLACE FUNCTION public.taxi_driver_submit_vehicle_application(
 p_vehicle_make text,p_vehicle_color text,p_vehicle_plate text,p_vehicle_year integer,p_vehicle_category text,
 p_driver_license_front_url text,p_car_reg_front_url text,p_car_photo_url text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE v_driver_id uuid:=auth.uid(); v_application_id uuid;
BEGIN
 IF v_driver_id IS NULL THEN RAISE EXCEPTION 'Требуется активная сессия водителя' USING errcode='42501'; END IF;
 IF nullif(btrim(p_vehicle_make),'') IS NULL OR nullif(btrim(p_vehicle_color),'') IS NULL
    OR nullif(btrim(p_vehicle_plate),'') IS NULL OR p_vehicle_year NOT BETWEEN 1900 AND 2100
    OR p_vehicle_category NOT IN ('passenger','minivan','cargo','moped','tow_truck') THEN
  RAISE EXCEPTION 'Заполните марку, цвет, госномер, год и тип транспорта' USING errcode='22023';
 END IF;
 IF nullif(p_driver_license_front_url,'') IS NULL OR nullif(p_car_reg_front_url,'') IS NULL
    OR nullif(p_car_photo_url,'') IS NULL
    OR left(p_driver_license_front_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/'
    OR left(p_car_reg_front_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/'
    OR left(p_car_photo_url,length(v_driver_id::text)+1)<>v_driver_id::text||'/' THEN
  RAISE EXCEPTION 'Загрузите три фотографии документов из своего профиля' USING errcode='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM public.taxi_orders o WHERE o.driver_id=v_driver_id
   AND o.status IN ('accepted','driverArriving','arrived','inProgress','reserved')) THEN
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

REVOKE ALL ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.taxi_driver_submit_vehicle_application(text,text,text,integer,text,text,text,text) TO authenticated;
