begin;

select plan(8);

insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2101'),
  ('e53d63e1-1386-4593-bbf1-c9419bec2102');
insert into public.employes (id, prenom, nom, role, auth_user_id, actif) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2111', 'Test', 'Proprietaire', 'PROPRIETAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2101', true),
  ('e53d63e1-1386-4593-bbf1-c9419bec2112', 'Test', 'Gestionnaire', 'GESTIONNAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2102', true);

set local role authenticated;
select set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2101', true);
select is((select count(*) from public.format_etiquettes), 1::bigint, 'Owner can read the setting');
select lives_ok(
  $$update public.format_etiquettes set largeur_mm = 20, hauteur_mm = 40 where id$$,
  'Owner can set dimensions'
);
select throws_ok(
  $$update public.format_etiquettes set largeur_mm = 2, hauteur_mm = 40 where id$$,
  '23514', null, 'Dimensions below the minimum are rejected'
);
select throws_ok(
  $$update public.format_etiquettes set largeur_mm = null, hauteur_mm = 40 where id$$,
  '23514', null, 'Partial dimensions are rejected'
);

select set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2102', true);
select is((select largeur_mm from public.format_etiquettes), 20::numeric, 'Manager sees shared dimensions');
with updated as (
  update public.format_etiquettes set largeur_mm = 30 where id returning 1
)
select is((select count(*) from updated), 0::bigint, 'Manager cannot change dimensions');
select set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2101', true);
select lives_ok(
  $$update public.format_etiquettes set largeur_mm = null, hauteur_mm = null where id$$,
  'Owner can restore default formats'
);
reset role;
set local role anon;
select throws_ok(
  $$select * from public.format_etiquettes$$,
  '42501', null, 'Anonymous users cannot read the setting'
);
reset role;
select * from finish();
rollback;
