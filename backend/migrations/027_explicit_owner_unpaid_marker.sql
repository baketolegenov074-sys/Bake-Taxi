-- 027: distinguish explicitly owner-marked unpaid orders from default unpaid payment state.
begin;
alter table public.taxi_orders
  add column if not exists owner_unpaid_marked_at timestamptz;

create or replace function public.taxi_owner_mark_order_unpaid_and_blacklist(
  p_pin text,p_order_id uuid,p_reason text
) returns void
language plpgsql security definer set search_path=''
as $$
declare v_passenger_id uuid;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  select passenger_id into v_passenger_id
  from public.taxi_orders where id=p_order_id for update;
  if not found then raise exception 'Заказ не найден'; end if;

  update public.taxi_orders
  set payment_status='unpaid',
      owner_unpaid_marked_at=now(),
      updated_at=now()
  where id=p_order_id;

  if v_passenger_id is not null then
    insert into public.taxi_passengers(user_id,is_blacklisted,blacklist_reason,updated_at)
      values(v_passenger_id,true,coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'),now())
    on conflict(user_id) do update set
      is_blacklisted=true,
      blacklist_reason=coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'),
      updated_at=now();

    insert into public.user_warnings(target_role,target_id,type,reason)
      values('passenger',v_passenger_id,'block',coalesce(nullif(trim(p_reason),''),'Не оплаченный заказ'));
  end if;
end;
$$;
commit;