-- 1-landing-demo · T2: the only way to write to `waitlist`.
-- Called by the Next.js server with the service key; never reachable from the browser.
-- SECURITY INVOKER on purpose: `service_role` gets only the table privileges it needs here.

create function public.join_waitlist(
  p_email          text,
  p_role           text,
  p_twitch_login   text,
  p_reason         text,
  p_consent        boolean,
  p_policy_version date,
  p_ip_hash        text,
  p_honeypot       boolean
) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  c_max_attempts constant int      := 5;
  c_window       constant interval := interval '10 minutes';
  v_email        text;
  v_twitch_login text;
  v_attempts     int;
  v_invalid      text[] := '{}';
begin
  -- Serialize attempts from the same connection so parallel requests cannot skip the limit.
  perform pg_advisory_xact_lock(hashtextextended('waitlist:' || p_ip_hash, 0));

  -- Every attempt counts, valid or not (AC-2.11).
  insert into public.rate_limit_hits (bucket, ip_hash) values ('waitlist', p_ip_hash);

  select count(*) into v_attempts
    from public.rate_limit_hits
   where bucket = 'waitlist'
     and ip_hash = p_ip_hash
     and hit_at > now() - c_window;

  if v_attempts > c_max_attempts then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  -- Bots get the usual confirmation, but nothing is saved (AC-2.10).
  if p_honeypot then
    return jsonb_build_object('status', 'ok');
  end if;

  -- The form cannot cause these: they mean a bug in the caller.
  if p_reason is null or p_reason not in ('lista_espera', 'reclamar_canal') then
    raise exception 'join_waitlist: unknown reason' using errcode = '22023';
  end if;
  if p_policy_version is null or p_policy_version > current_date then
    raise exception 'join_waitlist: invalid policy version' using errcode = '22023';
  end if;

  -- Same rules as `lib/validation/waitlist.ts` in conetza-web (AC-2.4).
  v_email        := btrim(p_email);
  v_twitch_login := nullif(regexp_replace(btrim(p_twitch_login), '^@', ''), '');

  if v_email is null
     or char_length(v_email) > 254
     or v_email !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$' then
    v_invalid := array_append(v_invalid, 'email');
  end if;

  if p_role is null
     or p_role not in ('streamer', 'vtuber', 'artist', 'editor', 'widgets', 'viewer') then
    v_invalid := array_append(v_invalid, 'role');
  end if;

  if (v_twitch_login is null and p_reason = 'reclamar_canal')  -- AC-8.5
     or v_twitch_login !~ '^[A-Za-z0-9_]{4,25}$' then
    v_invalid := array_append(v_invalid, 'twitch_login');
  end if;

  if p_consent is not true then
    v_invalid := array_append(v_invalid, 'consent');
  end if;

  if cardinality(v_invalid) > 0 then
    return jsonb_build_object('status', 'invalid', 'fields', to_jsonb(v_invalid));
  end if;

  -- Same answer whether or not the sign-up already existed (AC-2.6).
  insert into public.waitlist (email, role, twitch_login, reason, consent_at, policy_version)
  values (v_email, p_role, v_twitch_login, p_reason, now(), p_policy_version)
  on conflict (email_normalized, reason) do nothing;

  return jsonb_build_object('status', 'ok');
end;
$$;

comment on function public.join_waitlist(text, text, text, text, boolean, date, text, boolean) is
  'Validates, rate limits and saves a waitlist sign-up (1-landing-demo). Only for service_role.';

-- Postgres grants EXECUTE on new functions to PUBLIC: take it back.
revoke execute on function public.join_waitlist(text, text, text, text, boolean, date, text, boolean)
  from public, anon, authenticated;
grant execute on function public.join_waitlist(text, text, text, text, boolean, date, text, boolean)
  to service_role;

-- Explicit, so the function does not depend on the project's default privileges.
grant select, insert on table public.waitlist, public.rate_limit_hits to service_role;
