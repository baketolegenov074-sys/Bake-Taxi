-- Intercity parcels use the existing intercity dispatch pipeline but must not
-- participate in passenger-seat/carpool grouping.
begin;

alter table public.taxi_orders
  drop constraint if exists taxi_orders_booking_mode_check;

alter table public.taxi_orders
  add constraint taxi_orders_booking_mode_check
  check (booking_mode in ('salon', 'seats', 'parcel'));

commit;
