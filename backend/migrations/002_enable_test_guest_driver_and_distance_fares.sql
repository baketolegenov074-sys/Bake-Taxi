-- Temporary open test mode for anonymous passenger and driver apps.
-- Any anonymous-authenticated test client can enable its own driver profile.
drop policy if exists taxi_drivers_register_self on public.taxi_drivers;
create policy taxi_drivers_register_self
  on public.taxi_drivers for insert to authenticated
  with check (user_id = (select auth.uid()) and approval_status = 'approved');

drop policy if exists taxi_drivers_update_self_pending on public.taxi_drivers;
create policy taxi_drivers_update_self_pending
  on public.taxi_drivers for update to authenticated
  using (user_id = (select auth.uid()) and approval_status in ('pending','approved'))
  with check (user_id = (select auth.uid()) and approval_status = 'approved');

-- Preserve the passenger's route-distance calculation instead of forcing 250 KZT.
alter table public.taxi_orders drop constraint if exists taxi_orders_price_kzt_check;
alter table public.taxi_orders
  add constraint taxi_orders_price_kzt_check check (price_kzt >= 0 and price_kzt <= 10000000);

create or replace function public.taxi_prepare_order_insert()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  new.passenger_id := auth.uid();
  new.driver_id := null;
  new.status := 'searching';
  new.price_kzt := greatest(coalesce(new.price_kzt, 0), 0);
  new.boost_count := 0;
  new.created_at := now();
  new.updated_at := now();
  return new;
end;
$$;
