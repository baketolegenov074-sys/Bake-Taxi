-- 015: Secure support ticket submission for anonymous authenticated sessions.
-- Migrations 001-014 and owner PIN functions are intentionally unchanged.
begin;
create or replace function public.taxi_submit_support_ticket(
  p_sender_role text, p_sender_name text, p_sender_phone text, p_message text
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Требуется активная анонимная или пользовательская сессия' using errcode='42501';
  end if;
  if p_sender_role not in ('passenger','driver') then raise exception 'Недопустимая роль отправителя'; end if;
  if p_sender_role='driver' and not exists(select 1 from public.taxi_drivers d where d.user_id=auth.uid()) then
    raise exception 'Обращение водителя доступно только зарегистрированному водителю' using errcode='42501';
  end if;
  if p_message is null or char_length(trim(p_message)) not between 1 and 4000 then
    raise exception 'Сообщение должно содержать от 1 до 4000 символов';
  end if;
  insert into public.support_tickets(sender_id,sender_role,sender_name,sender_phone,message)
  values(auth.uid(),p_sender_role,nullif(trim(p_sender_name),''),nullif(trim(p_sender_phone),''),trim(p_message))
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.taxi_submit_support_ticket(text,text,text,text) from public,anon;
grant execute on function public.taxi_submit_support_ticket(text,text,text,text) to authenticated;
commit;
