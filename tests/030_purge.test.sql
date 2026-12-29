-- 1-landing-demo · T3: purge of rate_limit_hits and pg_cron jobs.
begin;
select plan(13);

-- ── Privileges ───────────────────────────────────────────────

select ok(not has_function_privilege('public', 'public.purge_rate_limit_hits()', 'execute'),
  'public no puede ejecutar purge_rate_limit_hits');
select ok(not has_function_privilege('anon', 'public.purge_rate_limit_hits()', 'execute'),
  'anon no puede ejecutar purge_rate_limit_hits');
select ok(not has_function_privilege('authenticated', 'public.purge_rate_limit_hits()', 'execute'),
  'authenticated no puede ejecutar purge_rate_limit_hits');
select ok((select 'search_path=""' = any (proconfig) from pg_proc
            where oid = 'public.purge_rate_limit_hits()'::regprocedure),
  'purge_rate_limit_hits fija un search_path vacío');

-- ── Purge ────────────────────────────────────────────────────

insert into public.rate_limit_hits (bucket, ip_hash, hit_at) values
  ('waitlist', 't3-old',    now() - interval '11 minutes'),
  ('events',   't3-old',    now() - interval '1 day'),
  ('waitlist', 't3-recent', now() - interval '9 minutes'),
  ('events',   't3-recent', now());

select lives_ok($$ select public.purge_rate_limit_hits() $$, 'la purga corre sin errores');
select is((select count(*)::int from public.rate_limit_hits where ip_hash = 't3-old'),
  0, 'borra los registros de más de 10 minutos de los dos buckets');
select is((select count(*)::int from public.rate_limit_hits where ip_hash = 't3-recent'),
  2, 'conserva los registros de los últimos 10 minutos');

insert into public.rate_limit_hits (bucket, ip_hash, hit_at)
values ('waitlist', 't3-old', now() - interval '11 minutes');

set local role service_role;
select is(
  public.join_waitlist('eva@example.com', 'viewer', null, 'lista_espera', true, current_date, 't3-new', false),
  '{"status": "ok"}'::jsonb, 'join_waitlist sigue guardando inscripciones');
reset role;
select is((select count(*)::int from public.rate_limit_hits where ip_hash = 't3-old'),
  0, 'join_waitlist purga los registros viejos de cualquier conexión');

-- ── pg_cron jobs ─────────────────────────────────────────────

select results_eq(
  $$ select schedule, command, active from cron.job where jobname = 'purge-rate-limit-hits' $$,
  $$ values ('* * * * *', 'select public.purge_rate_limit_hits()', true) $$,
  'la purga corre cada minuto');
select results_eq(
  $$ select schedule, active from cron.job where jobname = 'purge-cron-history' $$,
  $$ values ('0 4 * * 0', true) $$,
  'el historial de pg_cron se limpia una vez por semana');

insert into cron.job_run_details (runid, status, start_time, end_time) values
  (-1, 'succeeded', now() - interval '8 days', now() - interval '8 days'),
  (-2, 'succeeded', now() - interval '6 days', now() - interval '6 days');
do $$ begin
  execute (select command from cron.job where jobname = 'purge-cron-history');
end $$;
select is((select count(*)::int from cron.job_run_details where runid = -1),
  0, 'borra el historial de más de 7 días');
select is((select count(*)::int from cron.job_run_details where runid = -2),
  1, 'conserva el historial de los últimos 7 días');

select * from finish();
rollback;
