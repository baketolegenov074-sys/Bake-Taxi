-- 016_grant_tariff_and_admin_table_reads.sql
-- Repair Data API table privileges for the 014/015 OwnerAdmin and app tables.
-- Existing row-level policies remain the authorization boundary.

grant select on table public.taxi_service_tariffs to anon, authenticated;
grant select on table public.taxi_map_points to authenticated;
grant select on table public.taxi_passengers to authenticated;
grant select on table public.support_tickets to authenticated;

-- Public tariff catalogue: passengers can read enabled tariffs; taxi admins
-- can also read disabled tariffs in OwnerAdmin.
drop policy if exists taxi_tariffs_public_enabled_read on public.taxi_service_tariffs;
create policy taxi_tariffs_public_enabled_read
on public.taxi_service_tariffs
for select
to anon, authenticated
using (
  is_enabled
  or exists (
    select 1
    from public.taxi_admins a
    where a.user_id = (select auth.uid())
  )
);

-- Owner-only RPCs explicitly callable by authenticated sessions only.
-- Each SECURITY DEFINER function independently verifies taxi_admins membership.
revoke all on function public.taxi_owner_list_support_tickets() from public, anon;
grant execute on function public.taxi_owner_list_support_tickets() to authenticated;
revoke all on function public.taxi_owner_review_map_point(uuid, text) from public, anon;
grant execute on function public.taxi_owner_review_map_point(uuid, text) to authenticated;
revoke all on function public.taxi_owner_review_road_report(text, text) from public, anon;
grant execute on function public.taxi_owner_review_road_report(text, text) to authenticated;
revoke all on function public.taxi_owner_set_tariff_enabled(text, boolean) from public, anon;
grant execute on function public.taxi_owner_set_tariff_enabled(text, boolean) to authenticated;
revoke all on function public.taxi_owner_list_passengers() from public, anon;
grant execute on function public.taxi_owner_list_passengers() to authenticated;
revoke all on function public.taxi_owner_reply_support(uuid, text, boolean) from public, anon;
grant execute on function public.taxi_owner_reply_support(uuid, text, boolean) to authenticated;
revoke all on function public.taxi_owner_close_support(uuid) from public, anon;
grant execute on function public.taxi_owner_close_support(uuid) to authenticated;
revoke all on function public.taxi_owner_delete_support(uuid) from public, anon;
grant execute on function public.taxi_owner_delete_support(uuid) to authenticated;
revoke all on function public.taxi_owner_delete_passenger(uuid) from public, anon;
grant execute on function public.taxi_owner_delete_passenger(uuid) to authenticated;
revoke all on function public.taxi_owner_delete_driver(uuid) from public, anon;
grant execute on function public.taxi_owner_delete_driver(uuid) to authenticated;
revoke all on function public.taxi_owner_delete_order(uuid) from public, anon;
grant execute on function public.taxi_owner_delete_order(uuid) to authenticated;
revoke all on function public.taxi_owner_delete_cash_entry(bigint) from public, anon;
grant execute on function public.taxi_owner_delete_cash_entry(bigint) to authenticated;

-- Passenger/driver RPCs also require an authenticated session (anonymous Auth
-- sessions use the authenticated database role).
revoke all on function public.taxi_submit_support_ticket(text, text, text, text) from public, anon;
grant execute on function public.taxi_submit_support_ticket(text, text, text, text) to authenticated;
revoke all on function public.taxi_passenger_touch(text, text, text) from public, anon;
grant execute on function public.taxi_passenger_touch(text, text, text) to authenticated;
revoke all on function public.taxi_submit_driver_map_point(text, text, double precision, double precision) from public, anon;
grant execute on function public.taxi_submit_driver_map_point(text, text, double precision, double precision) to authenticated;
