-- 029: allow approved drivers to receive the limited intercity exchange feed while offline.
begin;
drop policy if exists intercity_routes_read_active_or_owner on public.intercity_routes;
create policy intercity_routes_read_catalogue
  on public.intercity_routes for select to anon, authenticated
  using (true);

drop policy if exists taxi_orders_read_intercity_exchange on public.taxi_orders;
create policy taxi_orders_read_intercity_exchange
  on public.taxi_orders for select to authenticated
  using (
    service='intercity' and status='searching' and driver_id is null
    and exists (
      select 1 from public.taxi_drivers d
      where d.user_id=(select auth.uid())
        and d.approval_status='approved'
        and coalesce(d.is_blocked,false)=false
    )
  );
commit;