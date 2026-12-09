-- 038_vehicle_tariff_eligibility
-- Server-side vehicle category, owner-approved tariffs, and minimum vehicle year.

ALTER TABLE public.taxi_drivers
  ADD COLUMN IF NOT EXISTS vehicle_category text NOT NULL DEFAULT 'passenger',
  ADD COLUMN IF NOT EXISTS vehicle_year integer,
  ADD COLUMN IF NOT EXISTS allowed_tariffs text[] NOT NULL DEFAULT ARRAY['economy']::text[];

ALTER TABLE public.taxi_service_tariffs
  ADD COLUMN IF NOT EXISTS min_vehicle_year integer NOT NULL DEFAULT 2005;

ALTER TABLE public.taxi_drivers
  ADD CONSTRAINT taxi_drivers_vehicle_category_check
    CHECK (vehicle_category IN ('passenger', 'tow_truck')),
  ADD CONSTRAINT taxi_drivers_vehicle_year_check
    CHECK (vehicle_year IS NULL OR vehicle_year BETWEEN 1900 AND 2100),
  ADD CONSTRAINT taxi_drivers_allowed_tariffs_check
    CHECK (
      allowed_tariffs <@ ARRAY['economy', 'comfort', 'comfort_plus', 'intercity', 'tow_truck']::text[]
      AND (
        (vehicle_category = 'passenger' AND NOT ('tow_truck' = ANY(allowed_tariffs)))
        OR
        (vehicle_category = 'tow_truck' AND allowed_tariffs <@ ARRAY['tow_truck']::text[])
      )
    );

ALTER TABLE public.taxi_service_tariffs
  ADD CONSTRAINT taxi_service_tariffs_min_vehicle_year_check
    CHECK (min_vehicle_year BETWEEN 1900 AND 2100);

COMMENT ON COLUMN public.taxi_drivers.vehicle_category IS
  'Owner-approved vehicle category: passenger or tow_truck.';
COMMENT ON COLUMN public.taxi_drivers.vehicle_year IS
  'Manufacture year; NULL means the vehicle is not yet eligible for dispatch.';
COMMENT ON COLUMN public.taxi_drivers.allowed_tariffs IS
  'Tariff keys approved by the owner for this driver.';
COMMENT ON COLUMN public.taxi_service_tariffs.min_vehicle_year IS
  'Minimum manufacture year required for this tariff.';

-- A driver cannot self-assign a tow-truck category or expand their tariff list.
-- New self-registration is normalized to passenger/economy; vehicle_year remains editable.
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
      NEW.allowed_tariffs := ARRAY['economy']::text[];
    END IF;
  ELSIF (
    NEW.vehicle_category IS DISTINCT FROM OLD.vehicle_category
    OR NEW.allowed_tariffs IS DISTINCT FROM OLD.allowed_tariffs
  ) THEN
    IF auth.uid() IS NOT NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
       ) THEN
      RAISE EXCEPTION 'Категорию автомобиля и разрешённые тарифы назначает владелец'
        USING errcode = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS taxi_driver_protect_vehicle_tariff_fields ON public.taxi_drivers;
CREATE TRIGGER taxi_driver_protect_vehicle_tariff_fields
BEFORE INSERT OR UPDATE ON public.taxi_drivers
FOR EACH ROW
EXECUTE FUNCTION public.taxi_driver_protect_vehicle_tariff_fields();

-- Preserve the existing document/approval gate and add a check that at least
-- one owner-approved, enabled tariff is valid for the vehicle year.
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

  IF NEW.is_online AND NOT EXISTS (
    SELECT 1
      FROM public.taxi_service_tariffs t
     WHERE t.id = ANY(NEW.allowed_tariffs)
       AND t.is_enabled = true
       AND NEW.vehicle_year IS NOT NULL
       AND NEW.vehicle_year >= t.min_vehicle_year
  ) THEN
    RAISE EXCEPTION 'Нет разрешённого тарифа, подходящего по году выпуска автомобиля'
      USING errcode = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS taxi_driver_guard_online_verification ON public.taxi_drivers;
CREATE TRIGGER taxi_driver_guard_online_verification
BEFORE INSERT OR UPDATE OF is_online, verification_status, approval_status, is_blocked, vehicle_category, vehicle_year, allowed_tariffs ON public.taxi_drivers
FOR EACH ROW
EXECUTE FUNCTION public.taxi_driver_guard_online_verification();

-- This trigger is the final guard for every assignment path: normal acceptance,
-- owner assignment, intercity reservation, and automatic carpool assignment.
CREATE OR REPLACE FUNCTION public.taxi_order_guard_driver_tariff_eligibility()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_vehicle_category text;
  v_vehicle_year integer;
  v_allowed_tariffs text[];
  v_tariff_key text;
  v_min_vehicle_year integer;
BEGIN
  IF NEW.driver_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id
     AND NOT (
       OLD.status IN ('searching', 'reserved')
       AND NEW.status = 'accepted'
     ) THEN
    RETURN NEW;
  END IF;

  SELECT d.vehicle_category, d.vehicle_year, d.allowed_tariffs
    INTO v_vehicle_category, v_vehicle_year, v_allowed_tariffs
    FROM public.taxi_drivers d
   WHERE d.user_id = NEW.driver_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Профиль водителя не найден' USING errcode = '42501';
  END IF;

  IF NEW.service = 'intercity' THEN
    v_tariff_key := 'intercity';
  ELSIF NEW.service = 'towTruck' THEN
    v_tariff_key := 'tow_truck';
  ELSIF NEW.service = 'cityTaxi' THEN
    SELECT t.id
      INTO v_tariff_key
      FROM public.taxi_service_tariffs t
     WHERE t.id = ANY(ARRAY['economy', 'comfort', 'comfort_plus']::text[])
       AND t.service = 'cityTaxi'
       AND (
         lower(btrim(t.id)) = lower(btrim(NEW.vehicle_class))
         OR lower(btrim(t.vehicle_class)) = lower(btrim(NEW.vehicle_class))
         OR lower(btrim(t.title)) = lower(btrim(NEW.vehicle_class))
       )
     ORDER BY t.sort_order, t.id
     LIMIT 1;

    IF v_tariff_key IS NULL THEN
      RAISE EXCEPTION 'Класс автомобиля не соответствует поддерживаемому тарифу'
        USING errcode = '42501';
    END IF;
  ELSE
    -- Delivery, freight, and mobile-service flows are outside this five-tariff
    -- eligibility set and retain their existing service-specific checks.
    RETURN NEW;
  END IF;

  IF v_vehicle_category = 'tow_truck' AND v_tariff_key <> 'tow_truck' THEN
    RAISE EXCEPTION 'Эвакуатор не допускается к пассажирским тарифам'
      USING errcode = '42501';
  END IF;

  IF v_vehicle_category = 'passenger' AND v_tariff_key = 'tow_truck' THEN
    RAISE EXCEPTION 'Легковой автомобиль не допущен к тарифу эвакуатора'
      USING errcode = '42501';
  END IF;

  IF NOT (v_tariff_key = ANY(v_allowed_tariffs)) THEN
    RAISE EXCEPTION 'Водитель не допущен владельцем к тарифу %', v_tariff_key
      USING errcode = '42501';
  END IF;

  SELECT t.min_vehicle_year
    INTO v_min_vehicle_year
    FROM public.taxi_service_tariffs t
   WHERE t.id = v_tariff_key;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Настройки тарифа % не найдены', v_tariff_key
      USING errcode = '42501';
  END IF;

  IF v_vehicle_year IS NULL OR v_vehicle_year < v_min_vehicle_year THEN
    RAISE EXCEPTION 'Автомобиль не проходит ограничение по году выпуска для тарифа %', v_tariff_key
      USING errcode = '42501';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS taxi_order_guard_driver_tariff_eligibility ON public.taxi_orders;
CREATE TRIGGER taxi_order_guard_driver_tariff_eligibility
BEFORE UPDATE OF driver_id, status ON public.taxi_orders
FOR EACH ROW
EXECUTE FUNCTION public.taxi_order_guard_driver_tariff_eligibility();

-- If the owner raises a tariff's minimum year, take drivers offline when none
-- of their approved, enabled tariffs remains eligible.
CREATE OR REPLACE FUNCTION public.taxi_tariff_min_vehicle_year_offline_ineligible_drivers()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF NEW.min_vehicle_year IS DISTINCT FROM OLD.min_vehicle_year THEN
    UPDATE public.taxi_drivers d
       SET is_online = false,
           updated_at = now()
     WHERE d.is_online
       AND NOT EXISTS (
         SELECT 1
           FROM public.taxi_service_tariffs t
          WHERE t.id = ANY(d.allowed_tariffs)
            AND t.is_enabled = true
            AND d.vehicle_year IS NOT NULL
            AND d.vehicle_year >= t.min_vehicle_year
       );
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS taxi_tariff_min_vehicle_year_offline_ineligible_drivers
  ON public.taxi_service_tariffs;
CREATE TRIGGER taxi_tariff_min_vehicle_year_offline_ineligible_drivers
AFTER UPDATE OF min_vehicle_year ON public.taxi_service_tariffs
FOR EACH ROW
EXECUTE FUNCTION public.taxi_tariff_min_vehicle_year_offline_ineligible_drivers();

-- Owner-only moderation endpoint.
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
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Нет прав владельца' USING errcode = '42501';
  END IF;

  IF p_driver_id IS NULL
     OR p_vehicle_category IS NULL
     OR p_vehicle_category NOT IN ('passenger', 'tow_truck')
     OR p_allowed_tariffs IS NULL
     OR array_position(p_allowed_tariffs, NULL) IS NOT NULL
     OR NOT (
       p_allowed_tariffs <@ ARRAY['economy', 'comfort', 'comfort_plus', 'intercity', 'tow_truck']::text[]
     ) THEN
    RAISE EXCEPTION 'Некорректная категория автомобиля или список тарифов'
      USING errcode = '22023';
  END IF;

  v_tariffs := ARRAY(
    SELECT DISTINCT u.tariff
      FROM unnest(p_allowed_tariffs) AS u(tariff)
     ORDER BY u.tariff
  );

  IF p_vehicle_category = 'passenger'
     AND 'tow_truck' = ANY(v_tariffs) THEN
    RAISE EXCEPTION 'Легковому автомобилю нельзя назначить тариф эвакуатора'
      USING errcode = '22023';
  END IF;

  IF p_vehicle_category = 'tow_truck'
     AND NOT (v_tariffs <@ ARRAY['tow_truck']::text[]) THEN
    RAISE EXCEPTION 'Эвакуатору разрешён только тариф эвакуатора'
      USING errcode = '22023';
  END IF;

  UPDATE public.taxi_drivers
     SET vehicle_category = p_vehicle_category,
         allowed_tariffs = v_tariffs,
         is_online = false,
         updated_at = now()
   WHERE user_id = p_driver_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Водитель не найден' USING errcode = 'P0002';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.taxi_driver_protect_vehicle_tariff_fields() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.taxi_driver_guard_online_verification() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.taxi_order_guard_driver_tariff_eligibility() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.taxi_tariff_min_vehicle_year_offline_ineligible_drivers() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid, text, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_set_driver_tariffs(uuid, text, text[]) TO authenticated, service_role;
