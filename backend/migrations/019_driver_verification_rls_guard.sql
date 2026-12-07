-- 019 hardening: prevent driver self-approval and preserve profile edits while pending.
begin;

drop policy if exists taxi_drivers_register_self on public.taxi_drivers;
create policy taxi_drivers_register_self on public.taxi_drivers
for insert to authenticated
with check (
  user_id=(select auth.uid())
  and approval_status='pending'
  and verification_status='draft'
  and is_online=false
);

drop policy if exists taxi_drivers_update_self_pending on public.taxi_drivers;
create policy taxi_drivers_update_self_pending on public.taxi_drivers
for update to authenticated
using (
  user_id=(select auth.uid())
  and approval_status in ('pending','approved')
)
with check (
  user_id=(select auth.uid())
  and approval_status in ('pending','approved')
);

create or replace function public.taxi_driver_protect_verification_fields()
returns trigger language plpgsql set search_path=''
as $$
begin
  if auth.uid() is not null
     and auth.uid()=new.user_id
     and current_user not in ('postgres','supabase_admin','service_role') then
    if tg_op='INSERT' then
      if new.approval_status <> 'pending'
         or new.verification_status <> 'draft'
         or new.is_online then
        raise exception 'Статус допуска назначает только администрация Bake Taxi' using errcode='42501';
      end if;
    else
      if new.approval_status is distinct from old.approval_status
         or new.verification_status is distinct from old.verification_status
         or new.rejection_reason is distinct from old.rejection_reason
         or new.driver_license_front_url is distinct from old.driver_license_front_url
         or new.driver_license_back_url is distinct from old.driver_license_back_url
         or new.car_reg_front_url is distinct from old.car_reg_front_url
         or new.car_reg_back_url is distinct from old.car_reg_back_url
         or new.car_photo_url is distinct from old.car_photo_url
         or new.is_blocked is distinct from old.is_blocked
         or new.balance_kzt is distinct from old.balance_kzt
         or new.priority_score is distinct from old.priority_score
         or new.cancels_today is distinct from old.cancels_today then
        raise exception 'Поля проверки и допуска изменяет только администрация Bake Taxi' using errcode='42501';
      end if;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists taxi_driver_protect_verification_fields on public.taxi_drivers;
create trigger taxi_driver_protect_verification_fields
before insert or update on public.taxi_drivers
for each row execute function public.taxi_driver_protect_verification_fields();

commit;