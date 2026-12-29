-- 1-landing-demo · T1: structure and permissions of waitlist, events and rate_limit_hits.
begin;
select plan(54);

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

select * from finish();
rollback;
