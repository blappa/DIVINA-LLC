begin;

insert into auth.users(id) values
  ('00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000104'),
  ('00000000-0000-4000-8000-000000000105'),
  ('00000000-0000-4000-8000-000000000106');
insert into public.employes(id, prenom, nom, role, auth_user_id) values
  ('00000000-0000-4000-8000-000000000201', 'Test', 'Proprietaire', 'PROPRIETAIRE', '00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000202', 'Test', 'Gestionnaire', 'GESTIONNAIRE', '00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000203', 'Test', 'Vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000204', 'Test', 'Autre vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000104'),
  ('00000000-0000-4000-8000-000000000205', 'Test', 'Livreur', 'LIVREUR', '00000000-0000-4000-8000-000000000105'),
  ('00000000-0000-4000-8000-000000000206', 'Test', 'Autre livreur', 'LIVREUR', '00000000-0000-4000-8000-000000000106');
insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
values ('00000000-0000-4000-8000-000000000301', 'FACTURE-TEST', 'Article facture', 600, 123, 10);
insert into public.commandes_vente(id, reference, cree_par, client, adresse_livraison, statut, montant_marchandise, frais_livraison, total)
values
  ('00000000-0000-4000-8000-000000000401', 'CV-FACTURE', '00000000-0000-4000-8000-000000000203', 'Client', 'Adresse', 'EN_ATTENTE', 1200, 50, 1250),
  ('00000000-0000-4000-8000-000000000402', 'CV-VALIDER', '00000000-0000-4000-8000-000000000203', 'Client', 'Adresse', 'A_VALIDER', 1200, 50, 1250),
  ('00000000-0000-4000-8000-000000000403', 'CV-OFFRE', '00000000-0000-4000-8000-000000000203', 'Client', 'Adresse', 'EN_ATTENTE', 1200, 50, 1250);
insert into public.commandes_vente_assignees(commande_id, employe_id)
values ('00000000-0000-4000-8000-000000000403', '00000000-0000-4000-8000-000000000204');
insert into public.commandes_vente_lignes(commande_id, article_id, code, produit, quantite, prix_unitaire, total)
values
  ('00000000-0000-4000-8000-000000000401', '00000000-0000-4000-8000-000000000301', 'FACTURE-TEST', 'Article facture', 2, 600, 1200),
  ('00000000-0000-4000-8000-000000000402', '00000000-0000-4000-8000-000000000301', 'FACTURE-TEST', 'Article facture', 2, 600, 1200),
  ('00000000-0000-4000-8000-000000000403', '00000000-0000-4000-8000-000000000301', 'FACTURE-TEST', 'Article facture', 2, 600, 1200);
insert into public.livraisons_commandes_vente(commande_id, livreur_id, affecte_par, statut, accepter_avant)
values ('00000000-0000-4000-8000-000000000401', '00000000-0000-4000-8000-000000000205', '00000000-0000-4000-8000-000000000201', 'EN_COURS', now() + interval '1 hour');
insert into public.livraisons_commandes_vente(commande_id, livreur_id, affecte_par, statut, accepter_avant, livreur_retrait_expire_id)
values ('00000000-0000-4000-8000-000000000403', null, '00000000-0000-4000-8000-000000000201', 'A_ACCEPTER', now() + interval '1 hour', '00000000-0000-4000-8000-000000000205');

set local role authenticated;
do $test$
declare
  v_auth uuid;
  v_facture jsonb;
begin
  foreach v_auth in array array[
    '00000000-0000-4000-8000-000000000101'::uuid,
    '00000000-0000-4000-8000-000000000102'::uuid,
    '00000000-0000-4000-8000-000000000103'::uuid
  ]
  loop
    perform set_config('request.jwt.claim.sub', v_auth::text, true);
    v_facture := public.get_facture_commande_vente('00000000-0000-4000-8000-000000000401');
    if v_facture -> 'commande' ->> 'reference' <> 'CV-FACTURE'
      or (v_facture -> 'commande' ->> 'total')::int <> 1250
      or (v_facture -> 'lignes' -> 0 ->> 'prix_unitaire')::int <> 600
      or v_facture::text ilike '%prix_achat%' then
      raise exception 'Contenu de facture incorrect pour %', v_auth;
    end if;
  end loop;
  foreach v_auth in array array[
    '00000000-0000-4000-8000-000000000104'::uuid,
    '00000000-0000-4000-8000-000000000105'::uuid,
    '00000000-0000-4000-8000-000000000106'::uuid
  ]
  loop
    perform set_config('request.jwt.claim.sub', v_auth::text, true);
    begin
      perform public.get_facture_commande_vente('00000000-0000-4000-8000-000000000401');
      raise exception 'Facture accessible à un employé non autorisé';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000104', true);
  v_facture := public.get_facture_commande_vente('00000000-0000-4000-8000-000000000403');
  if v_facture -> 'commande' ->> 'reference' <> 'CV-OFFRE' then
    raise exception 'Reçu inaccessible au vendeur affecté';
  end if;
  foreach v_auth in array array[
    '00000000-0000-4000-8000-000000000105'::uuid,
    '00000000-0000-4000-8000-000000000106'::uuid
  ]
  loop
    perform set_config('request.jwt.claim.sub', v_auth::text, true);
    begin
      perform public.get_facture_commande_vente('00000000-0000-4000-8000-000000000403');
      raise exception 'Reçu accessible au livreur';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  begin
    perform public.get_facture_commande_vente('00000000-0000-4000-8000-000000000402');
    raise exception 'Facture accessible avant validation';
  exception when insufficient_privilege then null;
  end;
end
$test$;
rollback;
