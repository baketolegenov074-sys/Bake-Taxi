-- Owner PIN rotation and realtime feeds for the owner console.
-- The initial owner PIN hash is provisioned separately in the production project.
create or replace function public.taxi_owner_change_pin(p_current_pin text, p_new_pin text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_hash text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.taxi_admins a where a.user_id = auth.uid()
  ) then
    raise exception 'Нет прав владельца' using errcode = '42501';
  end if;
  if p_current_pin is null or p_new_pin is null
     or length(p_new_pin) < 4 or length(p_new_pin) > 32 then
    return false;
  end if;
  select owner_pin_hash into v_hash from public.park_settings where id = 1 for update;
  if v_hash is null or extensions.crypt(p_current_pin, v_hash) <> v_hash then
    return false;
  end if;
  update public.park_settings
     set owner_pin_hash = extensions.crypt(p_new_pin, extensions.gen_salt('bf')),
         updated_at = now(), updated_by = auth.uid()
   where id = 1;
  return true;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'taxi_orders'
  ) then
    alter publication supabase_realtime add table public.taxi_orders;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'taxi_drivers'
  ) then
    alter publication supabase_realtime add table public.taxi_drivers;
  end if;
end $$;

grant execute on function public.taxi_owner_change_pin(text,text) to authenticated;
