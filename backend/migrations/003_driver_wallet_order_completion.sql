-- Driver wallet and atomic order-completion credit.
alter table public.taxi_drivers
  add column if not exists balance_kzt bigint not null default 0;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'taxi_drivers_balance_kzt_nonnegative'
      and conrelid = 'public.taxi_drivers'::regclass
  ) then
    alter table public.taxi_drivers
      add constraint taxi_drivers_balance_kzt_nonnegative check (balance_kzt >= 0);
  end if;
end
$$;

create table if not exists public.taxi_wallet_transactions (
  id bigint generated always as identity primary key,
  driver_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid not null unique references public.taxi_orders(id) on delete cascade,
  amount_kzt bigint not null check (amount_kzt > 0),
  created_at timestamptz not null default now()
);

alter table public.taxi_wallet_transactions enable row level security;

drop policy if exists taxi_wallet_transactions_read_self
  on public.taxi_wallet_transactions;
create policy taxi_wallet_transactions_read_self
  on public.taxi_wallet_transactions
  for select to authenticated
  using (driver_id = (select auth.uid()));

grant select on public.taxi_wallet_transactions to authenticated;

create or replace function public.taxi_update_order_status(p_order_id uuid, p_status text)
returns public.taxi_orders language plpgsql security definer set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.taxi_orders;
  v_old_status text;
  v_is_admin boolean;
  v_wallet_transaction_id bigint;
begin
  if v_user_id is null then
    raise exception 'Требуется авторизация' using errcode = '42501';
  end if;
  select * into v_order from public.taxi_orders where id = p_order_id for update;
  if not found then
    raise exception 'Заказ не найден' using errcode = 'P0002';
  end if;
  v_old_status := v_order.status;
  select exists(select 1 from public.taxi_admins a where a.user_id = v_user_id)
    into v_is_admin;
  if v_order.passenger_id = v_user_id then
    if p_status <> 'cancelled' or v_old_status not in ('searching','accepted','driverArriving') then
      raise exception 'Пассажир может отменить заказ только до начала поездки' using errcode = '42501';
    end if;
  elsif v_order.driver_id = v_user_id then
    if not ((v_old_status = 'accepted' and p_status in ('driverArriving','cancelled'))
      or (v_old_status = 'driverArriving' and p_status in ('inProgress','cancelled'))
      or (v_old_status = 'inProgress' and p_status = 'completed')) then
      raise exception 'Недопустимый переход статуса заказа' using errcode = '42501';
    end if;
  elsif not v_is_admin then
    raise exception 'Нет доступа к заказу' using errcode = '42501';
  end if;
  if p_status not in ('searching','accepted','driverArriving','inProgress','completed','cancelled') then
    raise exception 'Неизвестный статус заказа';
  end if;
  update public.taxi_orders set status = p_status, updated_at = now()
    where id = p_order_id returning * into v_order;
  if p_status = 'completed' and v_order.driver_id is not null and v_order.price_kzt > 0 then
    insert into public.taxi_wallet_transactions(driver_id, order_id, amount_kzt)
    values (v_order.driver_id, v_order.id, v_order.price_kzt)
    on conflict (order_id) do nothing
    returning id into v_wallet_transaction_id;
    if v_wallet_transaction_id is not null then
      update public.taxi_drivers
      set balance_kzt = balance_kzt + v_order.price_kzt, updated_at = now()
      where user_id = v_order.driver_id;
    end if;
  end if;
  insert into public.taxi_order_events(order_id, actor_id, event_type, old_status, new_status)
    values (p_order_id, v_user_id, 'status_changed', v_old_status, p_status);
  return v_order;
end;
$$;

revoke all on function public.taxi_update_order_status(uuid,text) from public, anon;
grant execute on function public.taxi_update_order_status(uuid,text) to authenticated;
