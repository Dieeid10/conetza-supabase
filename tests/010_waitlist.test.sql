-- 1-landing-demo · T1: structure and permissions of waitlist, events and rate_limit_hits.
-- T2: join_waitlist.
begin;
select plan(93);

-- ── Structure ────────────────────────────────────────────────

select has_table('public', 'waitlist', 'existe la tabla waitlist');
select has_table('public', 'events', 'existe la tabla events');
select has_table('public', 'rate_limit_hits', 'existe la tabla rate_limit_hits');

select columns_are('public', 'waitlist',
  array['id', 'email', 'email_normalized', 'role', 'twitch_login', 'reason',
        'consent_at', 'policy_version', 'created_at'],
  'waitlist tiene exactamente sus columnas');
select columns_are('public', 'events',
  array['id', 'name', 'props', 'created_at'],
  'events tiene exactamente sus columnas');
select columns_are('public', 'rate_limit_hits',
  array['bucket', 'ip_hash', 'hit_at'],
  'rate_limit_hits tiene exactamente sus columnas');

-- `ip_hash` is a daily-rotating hash, not an IP; any other column named like an IP fails.
select is_empty(
  $$ select table_name || '.' || column_name
       from information_schema.columns
      where table_schema = 'public'
        and table_name in ('waitlist', 'events', 'rate_limit_hits')
        and (column_name ~* '(^|_)ip(_|$)' or data_type in ('inet', 'cidr'))
        and column_name <> 'ip_hash' $$,
  'ninguna tabla guarda una IP');

select ok((select relrowsecurity from pg_class where oid = 'public.waitlist'::regclass),
  'waitlist tiene RLS activado');
select ok((select relrowsecurity from pg_class where oid = 'public.events'::regclass),
  'events tiene RLS activado');
select ok((select relrowsecurity from pg_class where oid = 'public.rate_limit_hits'::regclass),
  'rate_limit_hits tiene RLS activado');

select col_is_unique('public', 'waitlist', array['email_normalized', 'reason'],
  'waitlist es única por (email_normalized, reason)');

-- ── Privileges ───────────────────────────────────────────────

select table_privs_are('public', 'waitlist', 'anon', array[]::text[],
  'anon no tiene permisos sobre waitlist');
select table_privs_are('public', 'waitlist', 'authenticated', array[]::text[],
  'authenticated no tiene permisos sobre waitlist');
select table_privs_are('public', 'events', 'anon', array[]::text[],
  'anon no tiene permisos sobre events');
select table_privs_are('public', 'events', 'authenticated', array[]::text[],
  'authenticated no tiene permisos sobre events');
select table_privs_are('public', 'rate_limit_hits', 'anon', array[]::text[],
  'anon no tiene permisos sobre rate_limit_hits');
select table_privs_are('public', 'rate_limit_hits', 'authenticated', array[]::text[],
  'authenticated no tiene permisos sobre rate_limit_hits');

select sequence_privs_are('public', 'waitlist_id_seq', 'anon', array[]::text[],
  'anon no tiene permisos sobre waitlist_id_seq');
select sequence_privs_are('public', 'waitlist_id_seq', 'authenticated', array[]::text[],
  'authenticated no tiene permisos sobre waitlist_id_seq');
select sequence_privs_are('public', 'events_id_seq', 'anon', array[]::text[],
  'anon no tiene permisos sobre events_id_seq');
select sequence_privs_are('public', 'events_id_seq', 'authenticated', array[]::text[],
  'authenticated no tiene permisos sobre events_id_seq');

-- ── Read / insert / update / delete as anon and authenticated ─

create temporary table _forbidden (sql text, label text) on commit drop;
insert into _forbidden values
  ($$ select * from public.waitlist $$, 'leer waitlist'),
  ($$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
      values ('a@b.co', 'viewer', 'lista_espera', now(), current_date) $$, 'insertar en waitlist'),
  ($$ update public.waitlist set role = 'viewer' $$, 'modificar waitlist'),
  ($$ delete from public.waitlist $$, 'borrar de waitlist'),
  ($$ select * from public.events $$, 'leer events'),
  ($$ insert into public.events (name) values ('visit') $$, 'insertar en events'),
  ($$ update public.events set props = '{}' $$, 'modificar events'),
  ($$ delete from public.events $$, 'borrar de events'),
  ($$ select * from public.rate_limit_hits $$, 'leer rate_limit_hits'),
  ($$ insert into public.rate_limit_hits (bucket, ip_hash) values ('events', 'x') $$, 'insertar en rate_limit_hits'),
  ($$ update public.rate_limit_hits set ip_hash = 'y' $$, 'modificar rate_limit_hits'),
  ($$ delete from public.rate_limit_hits $$, 'borrar de rate_limit_hits');
grant select on _forbidden to anon, authenticated;

set local role anon;
select throws_ok(sql, '42501', null, 'anon no puede ' || label) from _forbidden;
reset role;

set local role authenticated;
select throws_ok(sql, '42501', null, 'authenticated no puede ' || label) from _forbidden;
reset role;

-- ── Constraints ──────────────────────────────────────────────

select throws_ok(
  $$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
     values (repeat('a', 249) || '@b.com', 'viewer', 'lista_espera', now(), current_date) $$,
  '23514', null, 'rechaza un email de más de 254 caracteres');

select throws_ok(
  $$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
     values ('a@b.co', 'admin', 'lista_espera', now(), current_date) $$,
  '23514', null, 'rechaza un rol fuera de la lista');

select throws_ok(
  $$ insert into public.waitlist (email, role, twitch_login, reason, consent_at, policy_version)
     values ('a@b.co', 'viewer', 'abc', 'lista_espera', now(), current_date) $$,
  '23514', null, 'rechaza un usuario de Twitch inválido');

select throws_ok(
  $$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
     values ('a@b.co', 'viewer', 'otro', now(), current_date) $$,
  '23514', null, 'rechaza un motivo fuera de la lista');

select throws_ok(
  $$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
     values ('a@b.co', 'streamer', 'reclamar_canal', now(), current_date) $$,
  '23514', null, 'reclamar_canal exige usuario de Twitch');

insert into public.waitlist (email, role, reason, consent_at, policy_version)
values ('ana@example.com', 'viewer', 'lista_espera', now(), current_date);

select throws_ok(
  $$ insert into public.waitlist (email, role, reason, consent_at, policy_version)
     values ('  ANA@Example.com ', 'vtuber', 'lista_espera', now(), current_date) $$,
  '23505', null, 'el mismo email con el mismo motivo no se repite (sin distinguir mayúsculas ni espacios)');

select lives_ok(
  $$ insert into public.waitlist (email, role, twitch_login, reason, consent_at, policy_version)
     values ('ana@example.com', 'streamer', 'ana_streams', 'reclamar_canal', now(), current_date) $$,
  'el mismo email con otro motivo se guarda aparte');

select throws_ok(
  $$ insert into public.events (name) values ('purchase') $$,
  '23514', null, 'events rechaza un nombre fuera de la lista');

select throws_ok(
  $$ insert into public.rate_limit_hits (bucket, ip_hash) values ('login', 'x') $$,
  '23514', null, 'rate_limit_hits rechaza un bucket fuera de la lista');


-- ── join_waitlist: privileges ──

select ok(not has_function_privilege('public', 'public.join_waitlist(text, text, text, text, boolean, date, text, boolean)', 'execute'),
  'public no puede ejecutar join_waitlist');
select ok(not has_function_privilege('anon', 'public.join_waitlist(text, text, text, text, boolean, date, text, boolean)', 'execute'),
  'anon no puede ejecutar join_waitlist');
select ok(not has_function_privilege('authenticated', 'public.join_waitlist(text, text, text, text, boolean, date, text, boolean)', 'execute'),
  'authenticated no puede ejecutar join_waitlist');
select ok(has_function_privilege('service_role', 'public.join_waitlist(text, text, text, text, boolean, date, text, boolean)', 'execute'),
  'service_role puede ejecutar join_waitlist');
select ok((select 'search_path=""' = any (proconfig) from pg_proc
            where oid = 'public.join_waitlist(text, text, text, text, boolean, date, text, boolean)'::regprocedure),
  'join_waitlist fija un search_path vacío');

-- From here on, as the server calls it.
set local role service_role;

-- ── join_waitlist: saving and deduplication ──

select is(
  public.join_waitlist('  Beto@Example.com ', 'streamer', ' @beto_live ', 'lista_espera', true, current_date, 't2-a', false),
  '{"status": "ok"}'::jsonb, 'guarda una inscripción válida');
select results_eq(
  $$ select email, role, twitch_login, reason, consent_at = now(), policy_version = current_date
       from public.waitlist where email_normalized = 'beto@example.com' $$,
  $$ values ('Beto@Example.com', 'streamer', 'beto_live', 'lista_espera', true, true) $$,
  'guarda el email sin espacios, el usuario sin "@", el motivo, el consentimiento y la política');
select is(
  public.join_waitlist('BETO@example.com', 'vtuber', null, 'lista_espera', true, current_date, 't2-a', false),
  '{"status": "ok"}'::jsonb, 'un email repetido recibe la misma respuesta');
select results_eq(
  $$ select role from public.waitlist where email_normalized = 'beto@example.com' $$,
  $$ values ('streamer') $$,
  'un email repetido no se duplica ni pisa la inscripción original');
select is(
  public.join_waitlist('beto@example.com', 'streamer', 'beto_live', 'reclamar_canal', true, current_date, 't2-a', false),
  '{"status": "ok"}'::jsonb, 'acepta el mismo email con otro motivo');
select is(
  (select count(*)::int from public.waitlist where email_normalized = 'beto@example.com'),
  2, 'cada motivo se guarda como una inscripción aparte');
select is(
  public.join_waitlist('caro@example.com', 'viewer', '', 'lista_espera', true, current_date, 't2-b', false),
  '{"status": "ok"}'::jsonb, 'el usuario de Twitch vacío es opcional en lista_espera');
select is(
  (select twitch_login from public.waitlist where email = 'caro@example.com'),
  null, 'el usuario de Twitch vacío se guarda como null');

-- ── join_waitlist: validation (one connection per case) ──

select is(
  public.join_waitlist('sin-arroba', 'viewer', null, 'lista_espera', true, current_date, 't2-v1', false),
  '{"status": "invalid", "fields": ["email"]}'::jsonb, 'rechaza un email sin formato válido');
select is(
  public.join_waitlist('a b@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-v2', false),
  '{"status": "invalid", "fields": ["email"]}'::jsonb, 'rechaza un email con espacios en el medio');
select is(
  public.join_waitlist(repeat('a', 243) || '@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-v3', false),
  '{"status": "invalid", "fields": ["email"]}'::jsonb, 'rechaza un email de 255 caracteres');
select is(
  public.join_waitlist(null, 'viewer', null, 'lista_espera', true, current_date, 't2-v4', false),
  '{"status": "invalid", "fields": ["email"]}'::jsonb, 'rechaza un email nulo');
select is(
  public.join_waitlist('x@example.com', 'admin', null, 'lista_espera', true, current_date, 't2-v5', false),
  '{"status": "invalid", "fields": ["role"]}'::jsonb, 'rechaza un rol fuera de la lista');
select is(
  public.join_waitlist('x@example.com', null, null, 'lista_espera', true, current_date, 't2-v6', false),
  '{"status": "invalid", "fields": ["role"]}'::jsonb, 'rechaza un rol nulo');
select is(
  public.join_waitlist('x@example.com', 'viewer', 'abc', 'lista_espera', true, current_date, 't2-v7', false),
  '{"status": "invalid", "fields": ["twitch_login"]}'::jsonb, 'rechaza un usuario de Twitch de 3 caracteres');
select is(
  public.join_waitlist('x@example.com', 'viewer', repeat('a', 26), 'lista_espera', true, current_date, 't2-v8', false),
  '{"status": "invalid", "fields": ["twitch_login"]}'::jsonb, 'rechaza un usuario de Twitch de 26 caracteres');
select is(
  public.join_waitlist('x@example.com', 'viewer', 'con-guion', 'lista_espera', true, current_date, 't2-v9', false),
  '{"status": "invalid", "fields": ["twitch_login"]}'::jsonb, 'rechaza caracteres no permitidos en el usuario de Twitch');
select is(
  public.join_waitlist('x@example.com', 'viewer', null, 'reclamar_canal', true, current_date, 't2-v10', false),
  '{"status": "invalid", "fields": ["twitch_login"]}'::jsonb, 'reclamar_canal exige el usuario de Twitch');
select is(
  public.join_waitlist('x@example.com', 'viewer', '@', 'reclamar_canal', true, current_date, 't2-v11', false),
  '{"status": "invalid", "fields": ["twitch_login"]}'::jsonb, 'una "@" sola no cuenta como usuario de Twitch');
select is(
  public.join_waitlist('x@example.com', 'viewer', null, 'lista_espera', false, current_date, 't2-v12', false),
  '{"status": "invalid", "fields": ["consent"]}'::jsonb, 'exige el consentimiento');
select is(
  public.join_waitlist('x@example.com', 'viewer', null, 'lista_espera', null, current_date, 't2-v13', false),
  '{"status": "invalid", "fields": ["consent"]}'::jsonb, 'un consentimiento nulo no vale');
select is(
  public.join_waitlist('', '', 'x', 'lista_espera', false, current_date, 't2-v14', false),
  '{"status": "invalid", "fields": ["email", "role", "twitch_login", "consent"]}'::jsonb, 'devuelve todos los campos con error');
select is(
  (select count(*)::int from public.waitlist where email = 'x@example.com'),
  0, 'una inscripción inválida no se guarda');
select is(
  public.join_waitlist(repeat('a', 242) || '@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-v0', false),
  '{"status": "ok"}'::jsonb, 'acepta un email de 254 caracteres');
select throws_ok(
  $$ select public.join_waitlist('x@example.com', 'viewer', null, 'otro', true, current_date, 't2-e', false) $$,
  '22023', null, 'un motivo desconocido lanza una excepción');
select throws_ok(
  $$ select public.join_waitlist('x@example.com', 'viewer', null, null, true, current_date, 't2-e', false) $$,
  '22023', null, 'un motivo nulo lanza una excepción');
select throws_ok(
  $$ select public.join_waitlist('x@example.com', 'viewer', null, 'lista_espera', true, current_date + 1, 't2-e', false) $$,
  '22023', null, 'una política con fecha futura lanza una excepción');
select throws_ok(
  $$ select public.join_waitlist('x@example.com', 'viewer', null, 'lista_espera', true, null, 't2-e', false) $$,
  '22023', null, 'una política nula lanza una excepción');

-- ── join_waitlist: honeypot ──

select is(
  public.join_waitlist('bot@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-bot', true),
  '{"status": "ok"}'::jsonb, 'con el campo trampa responde la confirmación habitual');
select is(
  (select count(*)::int from public.waitlist where email = 'bot@example.com'),
  0, 'con el campo trampa no guarda nada');

-- ── join_waitlist: rate limit ──

-- Four earlier attempts inside the window, plus one that is already too old to count.
insert into public.rate_limit_hits (bucket, ip_hash, hit_at)
select 'waitlist', 't2-limit', now() - interval '9 minutes' from generate_series(1, 4);
insert into public.rate_limit_hits (bucket, ip_hash, hit_at)
values ('waitlist', 't2-limit', now() - interval '11 minutes');

select is(
  public.join_waitlist('mal', 'viewer', null, 'lista_espera', true, current_date, 't2-limit', false),
  '{"status": "invalid", "fields": ["email"]}'::jsonb, 'el 5.º intento en 10 minutos todavía se procesa');
select is(
  public.join_waitlist('dani@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-limit', false),
  '{"status": "rate_limited"}'::jsonb, 'el 6.º intento se rechaza; los inválidos también cuentan');
select is(
  (select count(*)::int from public.waitlist where email = 'dani@example.com'),
  0, 'un intento rechazado por el límite no se guarda');
select is(
  public.join_waitlist('dani@example.com', 'viewer', null, 'lista_espera', true, current_date, 't2-other', false),
  '{"status": "ok"}'::jsonb, 'el límite de una conexión no afecta a otra');

reset role;

select * from finish();
rollback;
