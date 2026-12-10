-- 048_driver_ui_layout_config
-- Stores only the driver's bottom-navigation layout. Existing driver actions remain in APK.
begin;

create table if not exists public.taxi_driver_ui_config (
  config_id boolean primary key default true check (config_id is true),
  layout jsonb not null
    default '[
      {"id":"orders","label":"Заказы","action":"orders","icon":"▣","visible":true},
      {"id":"money","label":"Доход","action":"money","icon":"₸","visible":true},
      {"id":"intercity","label":"Межгород","action":"intercity","icon":"⇄","visible":true},
      {"id":"profile","label":"Профиль","action":"profile","icon":"●","visible":true}
    ]'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid
);

alter table public.taxi_driver_ui_config
  drop constraint if exists taxi_driver_ui_config_layout_is_array;
alter table public.taxi_driver_ui_config
  add constraint taxi_driver_ui_config_layout_is_array
  check (jsonb_typeof(layout) = 'array');

alter table public.taxi_driver_ui_config enable row level security;
revoke all on public.taxi_driver_ui_config from public, anon;
grant select, update on public.taxi_driver_ui_config to authenticated;

drop policy if exists "Authenticated drivers can read driver UI layout"
  on public.taxi_driver_ui_config;
create policy "Authenticated drivers can read driver UI layout"
  on public.taxi_driver_ui_config
  for select to authenticated
  using (true);

drop policy if exists "Only taxi admins can update driver UI layout"
  on public.taxi_driver_ui_config;
create policy "Only taxi admins can update driver UI layout"
  on public.taxi_driver_ui_config
  for update to authenticated
  using (
    exists (
      select 1
      from public.taxi_admins a
      where a.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1
      from public.taxi_admins a
      where a.user_id = (select auth.uid())
    )
  );

insert into public.taxi_driver_ui_config (config_id)
values (true)
on conflict (config_id) do nothing;

commit;
