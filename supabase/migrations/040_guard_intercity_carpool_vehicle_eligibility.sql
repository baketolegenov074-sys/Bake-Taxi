-- 040_guard_intercity_carpool_vehicle_eligibility
-- Prevent automatic carpool matching from selecting a driver whose vehicle is not approved for intercity.

CREATE OR REPLACE FUNCTION public.taxi_assign_intercity_carpool()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_candidate public.taxi_orders%rowtype;
  v_group_id uuid;
  v_used_seats integer;
  v_route_key text;
BEGIN
  IF NEW.service <> 'intercity'
     OR NEW.booking_mode <> 'seats'
     OR NEW.to_city IS NULL
     OR NEW.from_city IS NULL
     OR NEW.status <> 'searching'
     OR NEW.driver_id IS NOT NULL THEN
    RETURN NEW;
  END IF;

  v_route_key := lower(btrim(NEW.from_city)) || '|' || lower(btrim(NEW.to_city));
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_route_key, 34034));

  SELECT candidate.*
    INTO v_candidate
    FROM public.taxi_orders candidate
    JOIN public.taxi_drivers d ON d.user_id = candidate.driver_id
   WHERE candidate.id <> NEW.id
     AND candidate.service = 'intercity'
     AND candidate.booking_mode = 'seats'
     AND candidate.driver_id IS NOT NULL
     AND candidate.status IN ('accepted', 'driverArriving', 'arrived', 'inProgress')
     AND d.approval_status = 'approved'
     AND d.verification_status = 'approved'
     AND NOT COALESCE(d.is_blocked, false)
     AND d.vehicle_year IS NOT NULL
     AND 'intercity' = ANY(d.allowed_tariffs)
     AND EXISTS (
       SELECT 1
         FROM public.taxi_service_tariffs t
        WHERE t.id = 'intercity'
          AND t.is_enabled
          AND d.vehicle_year >= t.min_vehicle_year
     )
     AND lower(btrim(candidate.from_city)) = lower(btrim(NEW.from_city))
     AND lower(btrim(candidate.to_city)) = lower(btrim(NEW.to_city))
     AND candidate.created_at >= now() - interval '1 hour'
     AND COALESCE(candidate.scheduled_at, candidate.created_at) <=
         COALESCE(NEW.scheduled_at, NEW.created_at) + interval '1 hour'
     AND COALESCE(candidate.scheduled_at, candidate.created_at) >=
         COALESCE(NEW.scheduled_at, NEW.created_at) - interval '1 hour'
   ORDER BY candidate.created_at ASC
   LIMIT 1
   FOR UPDATE OF candidate;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  v_group_id := COALESCE(v_candidate.carpool_group_id, v_candidate.id);

  SELECT COALESCE(sum(o.seats_count), 0)::integer
    INTO v_used_seats
    FROM public.taxi_orders o
   WHERE (o.carpool_group_id = v_group_id OR o.id = v_group_id)
     AND o.status NOT IN ('cancelled', 'completed');

  IF v_used_seats + greatest(COALESCE(NEW.seats_count, 1), 1) > 4 THEN
    RETURN NEW;
  END IF;

  UPDATE public.taxi_orders
     SET carpool_group_id = v_group_id,
         updated_at = now()
   WHERE (id = v_candidate.id OR carpool_group_id = v_group_id)
     AND driver_id = v_candidate.driver_id
     AND status IN ('accepted', 'driverArriving', 'arrived', 'inProgress');

  UPDATE public.taxi_orders
     SET driver_id = v_candidate.driver_id,
         carpool_group_id = v_group_id,
         status = 'accepted',
         updated_at = now()
   WHERE id = NEW.id;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.taxi_assign_intercity_carpool() FROM PUBLIC, anon, authenticated;
