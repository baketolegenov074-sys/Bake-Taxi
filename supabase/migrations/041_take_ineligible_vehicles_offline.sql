-- 041_take_ineligible_vehicles_offline
-- Existing profiles without a verified manufacture year must not remain dispatchable.

UPDATE public.taxi_drivers d
   SET is_online = false,
       updated_at = now()
 WHERE d.is_online
   AND (
     d.approval_status <> 'approved'
     OR d.verification_status <> 'approved'
     OR COALESCE(d.is_blocked,false)
     OR d.vehicle_year IS NULL
     OR NOT EXISTS (
       SELECT 1
         FROM public.taxi_service_tariffs t
        WHERE t.id = ANY(d.allowed_tariffs)
          AND t.is_enabled
          AND d.vehicle_year >= t.min_vehicle_year
     )
   );
