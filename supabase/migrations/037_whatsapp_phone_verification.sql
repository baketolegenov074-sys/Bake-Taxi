-- Passenger WhatsApp phone verification (server-side only).
-- The app uses Supabase anonymous/authenticated sessions; each OTP is bound to auth.uid().

alter table public.taxi_passengers
  add column if not exists phone_verified boolean not null default false;

create table if not exists public.phone_verification_codes (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  phone text not null,
  passenger_name text,
  code_hash bytea not null,
  attempts integer not null default 0 check (attempts >= 0 and attempts <= 5),
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default pg_catalog.now()
);

create index if not exists phone_verification_codes_user_phone_created_idx
  on public.phone_verification_codes (user_id, phone, created_at desc);

create table if not exists public.whatsapp_outbox (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  phone text not null,
  message_text text not null,
  status text not null default 'queued'
    check (status in ('queued', 'processing', 'sent', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  last_error text,
  created_at timestamptz not null default pg_catalog.now(),
  processed_at timestamptz
);

create index if not exists whatsapp_outbox_queue_idx
  on public.whatsapp_outbox (created_at)
  where status = 'queued';

alter table public.phone_verification_codes enable row level security;
alter table public.whatsapp_outbox enable row level security;

revoke all on table public.phone_verification_codes from public, anon, authenticated;
revoke all on table public.whatsapp_outbox from public, anon, authenticated;
grant select, update on table public.whatsapp_outbox to service_role;

create or replace function public.taxi_request_whatsapp_otp(
  p_phone text,
  p_name text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_phone text;
  v_name text := nullif(pg_catalog.left(pg_catalog.btrim(coalesce(p_name, '')), 80), '');
  v_bytes bytea;
  v_random bigint;
  v_code text;
  v_request_count integer;
  v_last_request timestamptz;
begin
  if v_user_id is null then
    raise exception 'Требуется сессия пассажира' using errcode = '42501';
  end if;

  v_phone := pg_catalog.regexp_replace(pg_catalog.btrim(coalesce(p_phone, '')), '[^0-9+]', '', 'g');
  if v_phone ~ '^8[0-9]{10}$' then
    v_phone := '+7' || pg_catalog.substr(v_phone, 2);
  elsif v_phone ~ '^7[0-9]{10}$' then
    v_phone := '+' || v_phone;
  elsif v_phone ~ '^[0-9]{10}$' then
    v_phone := '+7' || v_phone;
  end if;

  if v_phone !~ '^\+[1-9][0-9]{7,14}$' then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'invalid_phone');
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user_id::text, 0));

  select count(*)::integer, max(c.created_at)
    into v_request_count, v_last_request
    from public.phone_verification_codes c
   where c.user_id = v_user_id
     and c.created_at > pg_catalog.now() - interval '1 hour';

  if v_request_count >= 5 then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'rate_limited');
  end if;

  if v_last_request is not null and v_last_request > pg_catalog.now() - interval '60 seconds' then
    return pg_catalog.jsonb_build_object(
      'success', false,
      'error', 'wait_before_resending',
      'retry_after_seconds',
      pg_catalog.greatest(1, 60 - pg_catalog.floor(pg_catalog.extract(epoch from (pg_catalog.now() - v_last_request)))::integer)
    );
  end if;

  update public.phone_verification_codes
     set consumed_at = pg_catalog.now()
   where user_id = v_user_id
     and consumed_at is null;

  if v_phone = '+77000000000' then
    v_code := '1234';
  else
    v_bytes := extensions.gen_random_bytes(4);
    v_random :=
        pg_catalog.get_byte(v_bytes, 0)::bigint * 16777216
      + pg_catalog.get_byte(v_bytes, 1)::bigint * 65536
      + pg_catalog.get_byte(v_bytes, 2)::bigint * 256
      + pg_catalog.get_byte(v_bytes, 3)::bigint;
    v_code := (1000 + (v_random % 9000))::text;
  end if;

  insert into public.phone_verification_codes (
    user_id, phone, passenger_name, code_hash, expires_at
  )
  values (
    v_user_id,
    v_phone,
    v_name,
    extensions.digest(v_code || ':' || v_user_id::text || ':' || v_phone, 'sha256'),
    pg_catalog.now() + interval '5 minutes'
  );

  if v_phone <> '+77000000000' then
    insert into public.whatsapp_outbox (user_id, phone, message_text)
    values (
      v_user_id,
      v_phone,
      'Код подтверждения BAKE: ' || v_code || '. Срок действия — 5 минут.'
    );
  end if;

  return pg_catalog.jsonb_build_object(
    'success', true,
    'expires_in_seconds', 300,
    'delivery', case when v_phone = '+77000000000' then 'test_number' else 'whatsapp_queue' end,
    'test_code', case when v_phone = '+77000000000' then '1234' else null end
  );
end;
$function$;

create or replace function public.taxi_verify_whatsapp_otp(
  p_phone text,
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_phone text;
  v_record public.phone_verification_codes%rowtype;
  v_expected_hash bytea;
begin
  if v_user_id is null then
    raise exception 'Требуется сессия пассажира' using errcode = '42501';
  end if;

  v_phone := pg_catalog.regexp_replace(pg_catalog.btrim(coalesce(p_phone, '')), '[^0-9+]', '', 'g');
  if v_phone ~ '^8[0-9]{10}$' then
    v_phone := '+7' || pg_catalog.substr(v_phone, 2);
  elsif v_phone ~ '^7[0-9]{10}$' then
    v_phone := '+' || v_phone;
  elsif v_phone ~ '^[0-9]{10}$' then
    v_phone := '+7' || v_phone;
  end if;

  if v_phone !~ '^\+[1-9][0-9]{7,14}$' or coalesce(p_code, '') !~ '^[0-9]{4}$' then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'invalid_input');
  end if;

  select c.*
    into v_record
    from public.phone_verification_codes c
   where c.user_id = v_user_id
     and c.phone = v_phone
     and c.consumed_at is null
   order by c.created_at desc
   limit 1
   for update;

  if not found then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'code_not_found_or_used');
  end if;

  if v_record.expires_at <= pg_catalog.now() then
    update public.phone_verification_codes
       set consumed_at = pg_catalog.now()
     where id = v_record.id;
    return pg_catalog.jsonb_build_object('success', false, 'error', 'code_expired');
  end if;

  if v_record.attempts >= 5 then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'attempts_exceeded');
  end if;

  v_expected_hash := extensions.digest(
    p_code || ':' || v_user_id::text || ':' || v_phone,
    'sha256'
  );

  if v_record.code_hash is distinct from v_expected_hash then
    update public.phone_verification_codes
       set attempts = attempts + 1
     where id = v_record.id;

    return pg_catalog.jsonb_build_object(
      'success', false,
      'error', 'wrong_code',
      'attempts_left', 4 - v_record.attempts
    );
  end if;

  update public.phone_verification_codes
     set consumed_at = pg_catalog.now()
   where id = v_record.id;

  insert into public.taxi_passengers (
    user_id, name, phone, phone_verified, last_seen_at, updated_at
  )
  values (
    v_user_id, v_record.passenger_name, v_phone, true, pg_catalog.now(), pg_catalog.now()
  )
  on conflict (user_id) do update
    set name = coalesce(excluded.name, public.taxi_passengers.name),
        phone = excluded.phone,
        phone_verified = true,
        last_seen_at = pg_catalog.now(),
        updated_at = pg_catalog.now();

  return pg_catalog.jsonb_build_object('success', true, 'phone_verified', true);
end;
$function$;

-- Keep later passenger touch/order events from replacing a verified phone number.
create or replace function public.taxi_passenger_touch(
  p_name text,
  p_phone text,
  p_platform text
)
returns void
language plpgsql
set search_path = ''
as $function$
begin
  if auth.uid() is null then
    raise exception 'Требуется сессия пассажира' using errcode = '42501';
  end if;
  if p_platform not in ('android', 'ios_web') then
    raise exception 'Недопустимая платформа';
  end if;

  insert into public.taxi_passengers(user_id, name, phone, platform, last_seen_at, updated_at)
  values (
    auth.uid(),
    nullif(pg_catalog.btrim(p_name), ''),
    nullif(pg_catalog.btrim(p_phone), ''),
    p_platform,
    pg_catalog.now(),
    pg_catalog.now()
  )
  on conflict (user_id) do update
    set name = coalesce(excluded.name, public.taxi_passengers.name),
        phone = case
          when not public.taxi_passengers.phone_verified
            then coalesce(excluded.phone, public.taxi_passengers.phone)
          else public.taxi_passengers.phone
        end,
        platform = excluded.platform,
        last_seen_at = pg_catalog.now(),
        updated_at = pg_catalog.now();
end;
$function$;

create or replace function public.taxi_passenger_count_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  insert into public.taxi_passengers (
    user_id, name, phone, orders_count, trips_count, last_seen_at, updated_at
  )
  values (
    new.passenger_id,
    nullif(pg_catalog.btrim(new.passenger_name), ''),
    nullif(pg_catalog.btrim(new.passenger_phone), ''),
    1,
    case when new.status = 'completed' then 1 else 0 end,
    new.created_at,
    pg_catalog.now()
  )
  on conflict (user_id) do update
    set name = coalesce(excluded.name, public.taxi_passengers.name),
        phone = case
          when not public.taxi_passengers.phone_verified
            then coalesce(excluded.phone, public.taxi_passengers.phone)
          else public.taxi_passengers.phone
        end,
        orders_count = public.taxi_passengers.orders_count + 1,
        trips_count = public.taxi_passengers.trips_count
          + case when new.status = 'completed' then 1 else 0 end,
        last_seen_at = greatest(public.taxi_passengers.last_seen_at, new.created_at),
        updated_at = pg_catalog.now();

  return new;
end;
$function$;

revoke all on function public.taxi_request_whatsapp_otp(text, text) from public, anon;
revoke all on function public.taxi_verify_whatsapp_otp(text, text) from public, anon;
grant execute on function public.taxi_request_whatsapp_otp(text, text) to authenticated;
grant execute on function public.taxi_verify_whatsapp_otp(text, text) to authenticated;
