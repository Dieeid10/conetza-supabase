-- 1-landing-demo · T4: the only way to write to `events`.
-- Called by the Next.js server with the service key; never reachable from the browser.
-- Closed list of events and keys (AC-17.7): anything else raises an exception, so no
-- IP, email or visitor identifier can slip in as an extra key (AC-17.5).

create function public.log_event(p_name text, p_props jsonb, p_ip_hash text) returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
  c_max_events constant int      := 120;
  c_window     constant interval := interval '10 minutes';
  c_max_length constant int      := 100;
  v_props      jsonb := p_props;
  v_events     int;
  v_valid      boolean;
begin
  perform public.purge_rate_limit_hits();

  -- Serialize events from the same connection so parallel requests cannot skip the limit.
  perform pg_advisory_xact_lock(hashtextextended('events:' || p_ip_hash, 0));

  insert into public.rate_limit_hits (bucket, ip_hash) values ('events', p_ip_hash);

  select count(*) into v_events
    from public.rate_limit_hits
   where bucket = 'events'
     and ip_hash = p_ip_hash
     and hit_at > now() - c_window;

  -- Over the limit the event is dropped silently: visitors must not notice (AC-17.6).
  if v_events > c_max_events then
    return;
  end if;

  if p_props is null or jsonb_typeof(p_props) <> 'object' then
    raise exception 'log_event: props must be an object' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_each(p_props) as prop
     where jsonb_typeof(prop.value) <> 'string'
        or char_length(prop.value #>> '{}') > c_max_length
  ) then
    raise exception 'log_event: props must be strings of up to % characters', c_max_length
      using errcode = '22023';
  end if;

  case p_name
    when 'visit' then
      -- `page` is a path without query string; `source`, a known code or only a domain (AC-17.2).
      v_valid := p_props - array['page', 'source'] = '{}'
        and p_props ->> 'page' ~ '^/[^\s?#@]*$'
        and (not p_props ? 'source'
             or p_props ->> 'source' in ('x', 'ig', 'tiktok', 'twitch', 'discord')
             or p_props ->> 'source' ~ '^ref:[a-z0-9.-]+(:[0-9]+)?$');

    when 'search' then
      v_valid := p_props - array['section', 'query'] = '{}'
        and p_props ->> 'section' in ('buscador', 'collab', 'artistas')
        and p_props ? 'query';
      if v_valid then
        -- Second line of defense after `sanitize` in conetza-web (AC-17.3). It does not require
        -- a dot in the domain, so an email cut short by the 100 character limit is caught too.
        v_props := jsonb_set(p_props, '{query}', to_jsonb(left(
          regexp_replace(p_props ->> 'query', '[^\s@]+@[^\s@]+', '[email]', 'g'), c_max_length)));
      end if;

    when 'click' then
      v_valid := p_props - array['target', 'reason'] = '{}'
        and case p_props ->> 'target'
              when 'waitlist' then p_props ->> 'reason' in ('lista_espera', 'reclamar_canal')
              when 'discord'  then not p_props ? 'reason'
            end;

    else
      v_valid := false;
  end case;

  if v_valid is not true then
    raise exception 'log_event: unknown event or invalid props' using errcode = '22023';
  end if;

  insert into public.events (name, props) values (p_name, v_props);
end;
$$;

comment on function public.log_event(text, jsonb, text) is
  'Validates, rate limits and saves an anonymous usage event (1-landing-demo). Only for service_role.';

-- Postgres grants EXECUTE on new functions to PUBLIC: take it back.
revoke execute on function public.log_event(text, jsonb, text) from public, anon, authenticated;
grant execute on function public.log_event(text, jsonb, text) to service_role;

-- Explicit, so the function does not depend on the project's default privileges.
grant select, insert on table public.events to service_role;
