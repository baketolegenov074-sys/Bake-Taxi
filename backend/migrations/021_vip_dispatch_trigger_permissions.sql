-- 021: Run the order insert trigger with definer rights so it can see all eligible drivers.
begin;
alter function public.taxi_prepare_order_insert() security definer;
commit;
