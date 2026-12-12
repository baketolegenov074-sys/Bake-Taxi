-- Dynamic Gazelle freight tariffs, owner PIN management, and server-side order pricing.
-- Applied to Supabase project cnyshqvdonqhkkcqgucf.

create table if not exists public.taxi_gazelle_tariffs (
  code text primary key check (code in ('small','medium','large')),
  title text not null,
  max_weight_kg integer not null check (max_weight_kg > 0),
  max_volume_m3 numeric(8,2) not null check (max_volume_m3 > 0),
  base_price_kzt integer not null check (base_price_kzt >= 0),
  per_km_kzt integer not null check (per_km_kzt >= 0),
  weight_coefficient numeric(8,3) not null default 1 check (weight_coefficient > 0),
  volume_coefficient numeric(8,3) not null default 1 check (volume_coefficient > 0),
  is_enabled boolean not null default true,
  version bigint not null default 1,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

insert into public.taxi_gazelle_tariffs
(code,title,max_weight_kg,max_volume_m3,base_price_kzt,per_km_kzt,weight_coefficient,volume_coefficient,is_enabled)
values
('small','Малый груз',700,5,1500,150,1,1,true),
('medium','Средний груз',1500,10,2500,200,1,1,true),
('large','Большой груз',3000,20,4000,250,1,1,true)
on conflict (code) do nothing;

create table if not exists public.taxi_gazelle_tariff_history (
  id bigint generated always as identity primary key,
  tariff_code text not null references public.taxi_gazelle_tariffs(code),
  old_values jsonb not null,
  new_values jsonb not null,
  changed_by uuid references auth.users(id),
  changed_at timestamptz not null default now()
);

alter table public.taxi_orders
  add column if not exists cargo_weight_kg numeric(10,2),
  add column if not exists cargo_volume_m3 numeric(10,2),
  add column if not exists route_distance_km numeric(10,2),
  add column if not exists tariff_snapshot jsonb;

alter table public.taxi_gazelle_tariffs enable row level security;
alter table public.taxi_gazelle_tariff_history enable row level security;
revoke all on public.taxi_gazelle_tariffs from public, anon, authenticated;
grant select on public.taxi_gazelle_tariffs to anon, authenticated;
drop policy if exists "public reads enabled gazelle tariffs" on public.taxi_gazelle_tariffs;
create policy "public reads enabled gazelle tariffs"
on public.taxi_gazelle_tariffs for select to anon, authenticated
using (is_enabled = true);
drop policy if exists "owner reads all gazelle tariffs" on public.taxi_gazelle_tariffs;
create policy "owner reads all gazelle tariffs"
on public.taxi_gazelle_tariffs for select to authenticated
using (exists (select 1 from public.taxi_admins a where a.user_id = (select auth.uid())));
revoke all on public.taxi_gazelle_tariff_history from public, anon, authenticated;

create or replace function public.taxi_owner_list_gazelle_tariffs(p_pin text)
returns setof public.taxi_gazelle_tariffs
language plpgsql security definer set search_path = ''
as $$
begin
  perform public.taxi_owner_assert_pin(p_pin);
  return query select * from public.taxi_gazelle_tariffs order by
    case code when 'small' then 1 when 'medium' then 2 else 3 end;
end;
$$;

create or replace function public.taxi_owner_save_gazelle_tariff(
  p_pin text, p_code text, p_max_weight_kg integer, p_max_volume_m3 numeric,
  p_base_price_kzt integer, p_per_km_kzt integer,
  p_weight_coefficient numeric, p_volume_coefficient numeric, p_is_enabled boolean
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_old public.taxi_gazelle_tariffs%rowtype;
  v_new public.taxi_gazelle_tariffs%rowtype;
begin
  perform public.taxi_owner_assert_pin(p_pin);
  if p_code not in ('small','medium','large')
     or p_max_weight_kg not between 1 and 100000
     or p_max_volume_m3 not between 0.01 and 1000
     or p_base_price_kzt not between 0 and 100000000
     or p_per_km_kzt not between 0 and 1000000
     or p_weight_coefficient not between 0.001 and 100
     or p_volume_coefficient not between 0.001 and 100 then
    raise exception 'Некорректные параметры тарифа' using errcode = '22023';
  end if;
  select * into v_old from public.taxi_gazelle_tariffs where code = p_code for update;
  if not found then raise exception 'Тариф не найден' using errcode = 'P0002'; end if;
  update public.taxi_gazelle_tariffs
     set max_weight_kg=p_max_weight_kg, max_volume_m3=p_max_volume_m3,
         base_price_kzt=p_base_price_kzt, per_km_kzt=p_per_km_kzt,
         weight_coefficient=p_weight_coefficient, volume_coefficient=p_volume_coefficient,
         is_enabled=coalesce(p_is_enabled,false), version=version+1,
         updated_at=now(), updated_by=auth.uid()
   where code=p_code returning * into v_new;
  insert into public.taxi_gazelle_tariff_history(tariff_code,old_values,new_values,changed_by)
  values (p_code,to_jsonb(v_old),to_jsonb(v_new),auth.uid());
end;
$$;

create or replace function public.taxi_apply_gazelle_tariff_to_order()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_tariff public.taxi_gazelle_tariffs%rowtype;
  v_price numeric;
begin
  if new.service <> 'freight' then return new; end if;
  select * into v_tariff from public.taxi_gazelle_tariffs
   where title=new.vehicle_class and is_enabled=true;
  if not found then
    raise exception 'Выбранный тариф Газели отключён или не найден' using errcode='22023';
  end if;
  if new.cargo_weight_kg is null or new.cargo_volume_m3 is null or new.route_distance_km is null
     or new.cargo_weight_kg<=0 or new.cargo_volume_m3<=0 or new.route_distance_km<=0 then
    raise exception 'Укажите вес, объём и маршрут груза' using errcode='22023';
  end if;
  if new.cargo_weight_kg>v_tariff.max_weight_kg or new.cargo_volume_m3>v_tariff.max_volume_m3 then
    raise exception 'Груз превышает ограничения тарифа %',v_tariff.title using errcode='22023';
  end if;
  v_price := (v_tariff.base_price_kzt + new.route_distance_km*v_tariff.per_km_kzt)
             * v_tariff.weight_coefficient * v_tariff.volume_coefficient;
  new.price_kzt := greatest(0,round(v_price))::integer;
  new.tariff_snapshot := jsonb_build_object(
    'code',v_tariff.code,'title',v_tariff.title,'max_weight_kg',v_tariff.max_weight_kg,
    'max_volume_m3',v_tariff.max_volume_m3,'base_price_kzt',v_tariff.base_price_kzt,
    'per_km_kzt',v_tariff.per_km_kzt,'weight_coefficient',v_tariff.weight_coefficient,
    'volume_coefficient',v_tariff.volume_coefficient,'version',v_tariff.version,
    'calculated_distance_km',new.route_distance_km,'cargo_weight_kg',new.cargo_weight_kg,
    'cargo_volume_m3',new.cargo_volume_m3);
  return new;
end;
$$;
drop trigger if exists taxi_apply_gazelle_tariff_to_order on public.taxi_orders;
create trigger taxi_apply_gazelle_tariff_to_order
before insert or update of service,vehicle_class,cargo_weight_kg,cargo_volume_m3,route_distance_km
on public.taxi_orders for each row execute function public.taxi_apply_gazelle_tariff_to_order();

revoke all on function public.taxi_owner_list_gazelle_tariffs(text) from public,anon;
revoke all on function public.taxi_owner_save_gazelle_tariff(text,text,integer,numeric,integer,integer,numeric,numeric,boolean) from public,anon;
revoke all on function public.taxi_apply_gazelle_tariff_to_order() from public,anon,authenticated;
grant execute on function public.taxi_owner_list_gazelle_tariffs(text) to authenticated;
grant execute on function public.taxi_owner_save_gazelle_tariff(text,text,integer,numeric,integer,integer,numeric,numeric,boolean) to authenticated;
