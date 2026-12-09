-- GREEN-API WhatsApp OTP delivery and Google Play test-phone bypass.
-- Provider credentials and webhook authentication are stored separately in Supabase Vault.

create extension if not exists pg_net with schema extensions;

create or replace function public.get_green_api_config(p_hook_secret text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expected text;
  v_url text;
  v_instance text;
  v_token text;
begin
  select decrypted_secret into v_expected
    from vault.decrypted_secrets
   where name = 'WHATSAPP_OUTBOX_WEBHOOK_SECRET';
  if v_expected is null or p_hook_secret is null or p_hook_secret <> v_expected then
    return null;
  end if;

  select decrypted_secret into v_url
    from vault.decrypted_secrets where name = 'GREEN_API_URL';
  select decrypted_secret into v_instance
    from vault.decrypted_secrets where name = 'GREEN_API_ID_INSTANCE';
  select decrypted_secret into v_token
    from vault.decrypted_secrets where name = 'GREEN_API_TOKEN_INSTANCE';

  if v_url is null or v_instance is null or v_token is null then
    return null;
  end if;

  return pg_catalog.jsonb_build_object(
    'api_url', pg_catalog.rtrim(v_url, '/'),
    'instance_id', v_instance,
    'instance_token', v_token
  );
end;
$$;

revoke all on function public.get_green_api_config(text) from public, anon, authenticated;
grant execute on function public.get_green_api_config(text) to service_role;

create or replace function public.notify_whatsapp_outbox_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_project_url text;
  v_hook_secret text;
begin
  if new.status <> 'queued' or new.phone = '+77000000000' then
    return new;
  end if;

  select decrypted_secret into v_project_url
    from vault.decrypted_secrets where name = 'BAKE_SUPABASE_PROJECT_URL';
  select decrypted_secret into v_hook_secret
    from vault.decrypted_secrets where name = 'WHATSAPP_OUTBOX_WEBHOOK_SECRET';

  if v_project_url is null or v_hook_secret is null then
    update public.whatsapp_outbox
       set status = 'failed',
           last_error = 'WhatsApp webhook secrets are not configured',
           processed_at = pg_catalog.now()
     where id = new.id;
    return new;
  end if;

  perform net.http_post(
    url := pg_catalog.rtrim(v_project_url, '/') || '/functions/v1/green-api-whatsapp-send',
    headers := pg_catalog.jsonb_build_object(
      'Content-Type', 'application/json',
      'x-bake-hook-secret', v_hook_secret
    ),
    body := pg_catalog.jsonb_build_object('outbox_id', new.id),
    timeout_milliseconds := 10000
  );

  return new;
end;
$$;

drop trigger if exists whatsapp_outbox_green_api_insert on public.whatsapp_outbox;
create trigger whatsapp_outbox_green_api_insert
after insert on public.whatsapp_outbox
for each row execute function public.notify_whatsapp_outbox_insert();

-- Google Play review account can verify with 1234 without requesting an OTP first.
create or replace function public.taxi_verify_whatsapp_otp(p_phone text, p_code text)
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

  if pg_catalog.left(v_phone, 1) <> '+' or pg_catalog.substring(v_phone from 2) !~ '^[1-9][0-9]{7,14}$' or coalesce(p_code, '') !~ '^[0-9]{4}$' then
    return pg_catalog.jsonb_build_object('success', false, 'error', 'invalid_input');
  end if;

  if v_phone = '+77000000000' and p_code = '1234' then
    insert into public.taxi_passengers (
      user_id, phone, phone_verified, last_seen_at, updated_at
    )
    values (
      v_user_id, v_phone, true, pg_catalog.now(), pg_catalog.now()
    )
    on conflict (user_id) do update
      set phone = excluded.phone,
          phone_verified = true,
          last_seen_at = pg_catalog.now(),
          updated_at = pg_catalog.now();

    return pg_catalog.jsonb_build_object('success', true, 'phone_verified', true, 'test_number', true);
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

revoke all on function public.taxi_verify_whatsapp_otp(text, text) from public, anon;
grant execute on function public.taxi_verify_whatsapp_otp(text, text) to authenticated;

create or replace function public.taxi_request_whatsapp_otp(p_phone text, p_name text default null)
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

  if pg_catalog.left(v_phone, 1) <> '+' or pg_catalog.substring(v_phone from 2) !~ '^[1-9][0-9]{7,14}$' then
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
      greatest(1, 60 - floor(extract(epoch from (pg_catalog.now() - v_last_request)))::integer)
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
      'Bake Taxi: ваш код подтверждения — ' || v_code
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

revoke all on function public.taxi_request_whatsapp_otp(text, text) from public, anon;
grant execute on function public.taxi_request_whatsapp_otp(text, text) to authenticated;
