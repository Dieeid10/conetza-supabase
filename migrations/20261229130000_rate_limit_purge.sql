-- 1-landing-demo · T3: per-IP hashes are dropped after 10 minutes (AC-2.12).
-- Purged every minute by pg_cron and also at the start of every join_waitlist call.

create extension if not exists pg_cron;

create function public.purge_rate_limit_hits() returns void
language sql
security invoker
set search_path = ''
as $$
  delete from public.rate_limit_hits where hit_at <= now() - interval '10 minutes';
$$;

comment on function public.purge_rate_limit_hits() is
  'Deletes rate limit hits older than 10 minutes. Run by pg_cron and by the functions that rate limit.';

revoke execute on function public.purge_rate_limit_hits() from public, anon, authenticated;
-- join_waitlist runs as its caller, so service_role needs both.
grant execute on function public.purge_rate_limit_hits() to service_role;
grant delete on table public.rate_limit_hits to service_role;

-- Same function as in 20261229120000_join_waitlist.sql, plus the purge as its first step.
create or replace function public.join_waitlist(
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
  perform public.purge_rate_limit_hits();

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

select cron.schedule(
  'purge-rate-limit-hits', '* * * * *',
  $$select public.purge_rate_limit_hits()$$
);

-- The job above adds a row per minute to the pg_cron history: keep only the last week.
select cron.schedule(
  'purge-cron-history', '0 4 * * 0',
  $$delete from cron.job_run_details where coalesce(end_time, start_time) < now() - interval '7 days'$$
);
