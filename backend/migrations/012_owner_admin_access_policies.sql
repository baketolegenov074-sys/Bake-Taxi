-- Owner-only row access for moderation and operational controls.
alter table public.taxi_admins enable row level security;
alter table public.taxi_drivers enable row level security;
alter table public.taxi_orders enable row level security;
alter table public.taxi_sos_alerts enable row level security;
alter table public.taxi_map_points enable row level security;

drop policy if exists taxi_admins_read_self on public.taxi_admins;
create policy taxi_admins_read_self on public.taxi_admins
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists taxi_drivers_admin_manage on public.taxi_drivers;
create policy taxi_drivers_admin_manage on public.taxi_drivers
  for all to authenticated
  using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())))
  with check (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));

drop policy if exists taxi_drivers_read_own_or_admin on public.taxi_drivers;
create policy taxi_drivers_read_own_or_admin on public.taxi_drivers
  for select to authenticated
  using (
    user_id = (select auth.uid())
    or exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

drop policy if exists taxi_orders_read_participants on public.taxi_orders;
create policy taxi_orders_read_participants on public.taxi_orders
  for select to authenticated
  using (
    passenger_id = (select auth.uid())
    or driver_id = (select auth.uid())
    or (
      status = 'searching'
      and exists (
        select 1 from public.taxi_drivers d
        where d.user_id = (select auth.uid())
          and d.approval_status = 'approved'
          and d.is_online = true
          and taxi_orders.service = any(d.services)
      )
    )
    or exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid()))
  );

drop policy if exists taxi_sos_alerts_driver_insert on public.taxi_sos_alerts;
create policy taxi_sos_alerts_driver_insert on public.taxi_sos_alerts
  for insert to authenticated with check (driver_id = (select auth.uid()));

drop policy if exists taxi_sos_alerts_driver_read_own on public.taxi_sos_alerts;
create policy taxi_sos_alerts_driver_read_own on public.taxi_sos_alerts
  for select to authenticated using (driver_id = (select auth.uid()));

drop policy if exists taxi_sos_alerts_owner_read on public.taxi_sos_alerts;
create policy taxi_sos_alerts_owner_read on public.taxi_sos_alerts
  for select to authenticated
  using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));

drop policy if exists taxi_sos_alerts_owner_update on public.taxi_sos_alerts;
create policy taxi_sos_alerts_owner_update on public.taxi_sos_alerts
  for update to authenticated
  using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())))
  with check (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));

drop policy if exists taxi_map_points_authenticated_read on public.taxi_map_points;
create policy taxi_map_points_authenticated_read on public.taxi_map_points
  for select to authenticated using (true);

drop policy if exists taxi_map_points_owner_insert on public.taxi_map_points;
create policy taxi_map_points_owner_insert on public.taxi_map_points
  for insert to authenticated
  with check (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));

drop policy if exists taxi_map_points_owner_update on public.taxi_map_points;
create policy taxi_map_points_owner_update on public.taxi_map_points
  for update to authenticated
  using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())))
  with check (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));

drop policy if exists taxi_map_points_owner_delete on public.taxi_map_points;
create policy taxi_map_points_owner_delete on public.taxi_map_points
  for delete to authenticated
  using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));
