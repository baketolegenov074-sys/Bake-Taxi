-- 049_payment_methods_config
begin;

alter table public.taxi_orders
  add column if not exists payment_method text not null default 'cash';

alter table public.taxi_orders
  drop constraint if exists taxi_orders_payment_method_check;
alter table public.taxi_orders
  add constraint taxi_orders_payment_method_check
  check (payment_method in ('cash', 'card', 'transfer'));

create table if not exists public.taxi_payment_config (
  config_id boolean primary key default true check (config_id is true),
  cash_enabled boolean not null default true,
  card_enabled boolean not null default true,
  transfer_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.taxi_payment_config enable row level security;
revoke all on public.taxi_payment_config from public;
revoke all on public.taxi_payment_config from anon, authenticated;
grant select on public.taxi_payment_config to anon, authenticated;
grant update on public.taxi_payment_config to authenticated;

drop policy if exists "Public can read payment methods" on public.taxi_payment_config;
create policy "Public can read payment methods"
  on public.taxi_payment_config
  for select to anon, authenticated
  using (true);

drop policy if exists "Taxi admins can update payment methods" on public.taxi_payment_config;
create policy "Taxi admins can update payment methods"
  on public.taxi_payment_config
  for update to authenticated
  using (
    exists (
      select 1 from public.taxi_admins a
      where a.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1 from public.taxi_admins a
      where a.user_id = (select auth.uid())
    )
  );

insert into public.taxi_payment_config (config_id)
values (true)
on conflict (config_id) do nothing;

commit;
