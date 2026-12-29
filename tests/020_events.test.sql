-- 1-landing-demo · T4: log_event.
begin;
select plan(41);

-- ── Privileges ──

select ok(not has_function_privilege('public', 'public.log_event(text, jsonb, text)', 'execute'),
  'public no puede ejecutar log_event');
select ok(not has_function_privilege('anon', 'public.log_event(text, jsonb, text)', 'execute'),
  'anon no puede ejecutar log_event');
select ok(not has_function_privilege('authenticated', 'public.log_event(text, jsonb, text)', 'execute'),
  'authenticated no puede ejecutar log_event');
select ok(has_function_privilege('service_role', 'public.log_event(text, jsonb, text)', 'execute'),
  'service_role puede ejecutar log_event');
select ok((select 'search_path=""' = any (proconfig) from pg_proc
            where oid = 'public.log_event(text, jsonb, text)'::regprocedure),
  'log_event fija un search_path vacío');

-- From here on, as the server calls it.
set local role service_role;

-- ── Accepted events ──

select lives_ok($$ select public.log_event('visit', '{"page": "/"}', 't4') $$,
  'acepta visit {"page": "/"}');
select lives_ok($$ select public.log_event('visit', '{"page": "/demo/buscador", "source": "tiktok"}', 't4') $$,
  'acepta visit {"page": "/demo/buscador", "source": "tiktok"}');
select lives_ok($$ select public.log_event('visit', '{"page": "/privacidad", "source": "ref:www.google.com"}', 't4') $$,
  'acepta visit {"page": "/privacidad", "source": "ref:www.google.com"}');
select lives_ok($$ select public.log_event('search', '{"section": "buscador", "query": "charlas tranquilas"}', 't4') $$,
  'acepta search {"section": "buscador", "query": "charlas tranquilas"}');
select lives_ok($$ select public.log_event('search', '{"section": "collab", "query": "terror"}', 't4') $$,
  'acepta search {"section": "collab", "query": "terror"}');
select lives_ok($$ select public.log_event('search', '{"section": "artistas", "query": "emotes"}', 't4') $$,
  'acepta search {"section": "artistas", "query": "emotes"}');
select lives_ok($$ select public.log_event('click', '{"target": "waitlist", "reason": "lista_espera"}', 't4') $$,
  'acepta click {"target": "waitlist", "reason": "lista_espera"}');
select lives_ok($$ select public.log_event('click', '{"target": "waitlist", "reason": "reclamar_canal"}', 't4') $$,
  'acepta click {"target": "waitlist", "reason": "reclamar_canal"}');
select lives_ok($$ select public.log_event('click', '{"target": "discord"}', 't4') $$,
  'acepta click {"target": "discord"}');
select results_eq(
  $$ select name, props from public.events order by id $$,
  $$ values
     ('visit', '{"page": "/"}'::jsonb),
     ('visit', '{"page": "/demo/buscador", "source": "tiktok"}'::jsonb),
     ('visit', '{"page": "/privacidad", "source": "ref:www.google.com"}'::jsonb),
     ('search', '{"section": "buscador", "query": "charlas tranquilas"}'::jsonb),
     ('search', '{"section": "collab", "query": "terror"}'::jsonb),
     ('search', '{"section": "artistas", "query": "emotes"}'::jsonb),
     ('click', '{"target": "waitlist", "reason": "lista_espera"}'::jsonb),
     ('click', '{"target": "waitlist", "reason": "reclamar_canal"}'::jsonb),
     ('click', '{"target": "discord"}'::jsonb) $$,
  'guarda cada evento tal como llegó');

-- ── Rejected events ──

select throws_ok($$ select public.log_event('purchase', '{}', 't4') $$,
  '22023', null, 'rechaza un evento fuera de la lista');
select throws_ok($$ select public.log_event('visit', null, 't4') $$,
  '22023', null, 'rechaza props nulo');
select throws_ok($$ select public.log_event('visit', '[]', 't4') $$,
  '22023', null, 'rechaza props que no es un objeto');
select throws_ok($$ select public.log_event('visit', '{}', 't4') $$,
  '22023', null, 'rechaza una visita sin página');
select throws_ok($$ select public.log_event('visit', '{"page": "/", "ip": "1.2.3.4"}', 't4') $$,
  '22023', null, 'rechaza una clave de más en visit');
select throws_ok($$ select public.log_event('visit', '{"page": 1}', 't4') $$,
  '22023', null, 'rechaza un valor que no es texto');
select throws_ok($$ select public.log_event('visit', '{"page": "/?email=ana"}', 't4') $$,
  '22023', null, 'rechaza una página con parámetros');
select throws_ok($$ select public.log_event('visit', jsonb_build_object('page', '/' || repeat('a', 100)), 't4') $$,
  '22023', null, 'rechaza una página de más de 100 caracteres');
select throws_ok($$ select public.log_event('visit', '{"page": "/", "source": "facebook"}', 't4') $$,
  '22023', null, 'rechaza un código de origen fuera de la lista');
select throws_ok($$ select public.log_event('visit', '{"page": "/", "source": "ref:google.com/search?q=x"}', 't4') $$,
  '22023', null, 'rechaza un origen con la dirección completa');
select throws_ok($$ select public.log_event('search', '{"section": "otra", "query": "x"}', 't4') $$,
  '22023', null, 'rechaza una sección desconocida');
select throws_ok($$ select public.log_event('search', '{"section": "buscador"}', 't4') $$,
  '22023', null, 'rechaza una búsqueda sin texto');
select throws_ok($$ select public.log_event('search', jsonb_build_object('section', 'buscador', 'query', repeat('a', 101)), 't4') $$,
  '22023', null, 'rechaza una búsqueda de más de 100 caracteres');
select throws_ok($$ select public.log_event('search', '{"section": "buscador", "query": "x", "email": "a@b.co"}', 't4') $$,
  '22023', null, 'rechaza una clave de más en search');
select throws_ok($$ select public.log_event('click', '{"target": "otro"}', 't4') $$,
  '22023', null, 'rechaza un destino de clic desconocido');
select throws_ok($$ select public.log_event('click', '{"target": "waitlist"}', 't4') $$,
  '22023', null, 'rechaza un clic en la lista de espera sin motivo');
select throws_ok($$ select public.log_event('click', '{"target": "waitlist", "reason": "otro"}', 't4') $$,
  '22023', null, 'rechaza un motivo desconocido');
select throws_ok($$ select public.log_event('click', '{"target": "discord", "reason": "lista_espera"}', 't4') $$,
  '22023', null, 'rechaza un clic en Discord con motivo');
select is((select count(*)::int from public.events), 9, 'un evento rechazado no se guarda');

-- ── Emails in searches ──

select public.log_event('search', '{"section": "buscador", "query": "soy ana@example.com y beto+x@mail.com.ar"}', 't4-mail');
select public.log_event('search', '{"section": "buscador", "query": "cortado ana@exam"}', 't4-mail');
select public.log_event('search', '{"section": "buscador", "query": "canal de @ana"}', 't4-mail');
select public.log_event('search', jsonb_build_object('section', 'buscador', 'query', repeat('b', 95) || ' a@b'), 't4-mail');

select results_eq(
  $$ select props ->> 'query' from public.events order by id offset 9 limit 3 $$,
  $$ values ('soy [email] y [email]'), ('cortado [email]'), ('canal de @ana') $$,
  'reemplaza los emails, también cortados, y no toca una mención con "@"');
select ok((select bool_and(char_length(props ->> 'query') <= 100) from public.events where name = 'search'),
  'el reemplazo no supera los 100 caracteres');

-- ── Rate limit ──

insert into public.rate_limit_hits (bucket, ip_hash) select 'events', 't4-limit' from generate_series(1, 119);
insert into public.rate_limit_hits (bucket, ip_hash, hit_at) values ('events', 't4-old', now() - interval '11 minutes');

select lives_ok($$ select public.log_event('search', '{"section": "buscador", "query": "e120"}', 't4-limit') $$,
  'el evento 120 en 10 minutos se acepta');
select lives_ok($$ select public.log_event('search', '{"section": "buscador", "query": "e121"}', 't4-limit') $$,
  'el evento 121 no falla');
select lives_ok($$ select public.log_event('search', '{"section": "buscador", "query": "otra"}', 't4-other') $$,
  'el límite de una conexión no afecta a otra');
select results_eq(
  $$ select props ->> 'query' from public.events where props ->> 'query' in ('e120', 'e121', 'otra') order by id $$,
  $$ values ('e120'), ('otra') $$,
  'el evento 121 se descarta en silencio');
select is((select count(*)::int from public.rate_limit_hits where ip_hash = 't4-old'),
  0, 'log_event purga los registros viejos');

reset role;

select * from finish();
rollback;
