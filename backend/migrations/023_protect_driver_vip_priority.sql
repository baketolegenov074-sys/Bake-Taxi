-- 023: Prevent drivers from changing their own VIP privilege.
begin;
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
         or new.is_online
         or new.vip_priority then
        raise exception 'Статус допуска и VIP-приоритет назначает только администрация Bake Taxi' using errcode='42501';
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
         or new.cancels_today is distinct from old.cancels_today
         or new.vip_priority is distinct from old.vip_priority then
        raise exception 'Поля проверки, допуска и VIP-приоритета изменяет только администрация Bake Taxi' using errcode='42501';
      end if;
    end if;
  end if;
  return new;
end;
$$;
commit;
