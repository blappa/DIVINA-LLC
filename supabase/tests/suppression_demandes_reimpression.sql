begin;

select plan(8);

insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2201'),
  ('e53d63e1-1386-4593-bbf1-c9419bec2202');
insert into public.employes (id, prenom, nom, role, auth_user_id, actif) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2211', 'Test', 'Proprietaire', 'PROPRIETAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2201', true),
  ('e53d63e1-1386-4593-bbf1-c9419bec2212', 'Test', 'Gestionnaire', 'GESTIONNAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2202', true);
insert into public.articles (id, code, nom, prix_vente, quantite) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2221', 'TEST-REIMPRESSION-SUPPRESSION', 'Test', 100, 1);
insert into public.demandes_reimpression_etiquette
  (id, article_id, demandeur_id, destinataire_id, code, produit, statut)
values
  ('e53d63e1-1386-4593-bbf1-c9419bec2231', 'e53d63e1-1386-4593-bbf1-c9419bec2221',
   'e53d63e1-1386-4593-bbf1-c9419bec2211', 'e53d63e1-1386-4593-bbf1-c9419bec2212',
   'TEST-REIMPRESSION-SUPPRESSION', 'En attente', 'A_IMPRIMER'),
  ('e53d63e1-1386-4593-bbf1-c9419bec2232', 'e53d63e1-1386-4593-bbf1-c9419bec2221',
   'e53d63e1-1386-4593-bbf1-c9419bec2211', 'e53d63e1-1386-4593-bbf1-c9419bec2212',
   'TEST-REIMPRESSION-SUPPRESSION', 'Terminée', 'TERMINEE');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2202', true);
select throws_ok(
  $$select public.supprimer_demande_reimpression('e53d63e1-1386-4593-bbf1-c9419bec2231', 'A_IMPRIMER')$$,
  '42501', null, 'Manager cannot delete a request'
);
with deleted as (
  delete from public.demandes_reimpression_etiquette
  where id = 'e53d63e1-1386-4593-bbf1-c9419bec2231' returning 1
)
select is((select count(*) from deleted), 0::bigint, 'RLS blocks direct manager deletion');
select set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2201', true);
select throws_ok(
  $$select public.supprimer_demande_reimpression('e53d63e1-1386-4593-bbf1-c9419bec2232', 'A_IMPRIMER')$$,
  'P0002', null, 'Changed status cannot be deleted with a stale confirmation'
);
select lives_ok(
  $$select public.supprimer_demande_reimpression('e53d63e1-1386-4593-bbf1-c9419bec2231', 'A_IMPRIMER')$$,
  'Owner cancels a pending request'
);
select is((select count(*) from public.get_demandes_reimpression_etiquette()
  where id = 'e53d63e1-1386-4593-bbf1-c9419bec2231'), 0::bigint, 'Cancelled request disappears');
select lives_ok(
  $$select public.supprimer_demande_reimpression('e53d63e1-1386-4593-bbf1-c9419bec2232', 'TERMINEE')$$,
  'Owner deletes a completed request'
);
select is((select count(*) from public.get_demandes_reimpression_etiquette()
  where id = 'e53d63e1-1386-4593-bbf1-c9419bec2232'), 0::bigint, 'Completed request disappears');
reset role;
set local role anon;
select throws_ok(
  $$select public.supprimer_demande_reimpression('e53d63e1-1386-4593-bbf1-c9419bec2231', 'A_IMPRIMER')$$,
  '42501', null, 'Anonymous users cannot call the function'
);
reset role;
select * from finish();
rollback;
