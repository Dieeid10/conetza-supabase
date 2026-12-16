-- Test de humo: verifica que pgTAP corre contra la base local.
begin;
select plan(1);

select has_schema('public', 'existe el esquema public');

select * from finish();
rollback;
