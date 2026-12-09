-- 044_owner_delete_driver
CREATE OR REPLACE FUNCTION public.taxi_owner_delete_driver(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.taxi_admins a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Нет прав владельца' USING errcode = '42501';
  END IF;

  IF p_id IS NULL THEN
    RAISE EXCEPTION 'Не указан водитель' USING errcode = '22023';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.taxi_orders o
    WHERE o.driver_id = p_id
      AND o.status IN (
        'reserved', 'accepted', 'driverArriving', 'arrived',
        'inProgress', 'in_progress'
      )
  ) THEN
    RAISE EXCEPTION 'Нельзя удалить водителя с активным заказом'
      USING errcode = '23503';
  END IF;

  DELETE FROM public.taxi_drivers WHERE user_id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Профиль водителя не найден' USING errcode = 'P0002';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.taxi_owner_delete_driver(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.taxi_owner_delete_driver(uuid) TO authenticated;
