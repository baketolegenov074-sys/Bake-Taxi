-- Prevent authenticated driver clients from editing their own wallet balance.
revoke update on table public.taxi_drivers from authenticated;
grant update (approval_status, services, is_online, updated_at)
  on table public.taxi_drivers to authenticated;
