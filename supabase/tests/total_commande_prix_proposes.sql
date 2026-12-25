begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_commande uuid := gen_random_uuid();
  v_ligne uuid := gen_random_uuid();
begin
  insert into public.groupes(id, label) values (v_groupe, v_groupe::text);
  insert into public.employes(id, prenom, nom, role, actif, groupe_id)
  values (v_employe, 'Test', 'Vendeur', 'VENDEUR', true, v_groupe);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
  values (v_article, v_article::text, 'Article test', 1000, 100, 10);
  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, frais_livraison, montant_marchandise, total
  ) values (v_commande, v_commande::text, v_employe, v_groupe, 'Test', 'Test',
    'A_VALIDER', now(), 50, 0, 50);
  insert into public.commandes_vente_lignes(
    id, commande_id, article_id, code, produit, quantite,
    prix_unitaire, prix_propose, prix_recu_client, total
  ) values
    (v_ligne, v_commande, v_article, v_article::text, 'Article test', 2, 1000, 700, 700, 2000),
    (gen_random_uuid(), v_commande, v_article, v_article::text, 'Article test', 1, 1000, null, 1000, 1000);
  update public.commandes_vente set montant_marchandise = 3000, total = 3050
  where id = v_commande;
  assert (select montant_marchandise = 2400 and total = 2450
    from public.commandes_vente where id = v_commande);

  update public.commandes_vente_lignes set prix_propose = 0, prix_recu_client = 0
  where id = v_ligne;
  update public.commandes_vente set total = 3050 where id = v_commande;
  assert (select montant_marchandise = 1000 and total = 1050
    from public.commandes_vente where id = v_commande);

  update public.commandes_vente_lignes set prix_a_valider = 900 where id = v_ligne;
  update public.commandes_vente set frais_livraison = 50 where id = v_commande;
  assert (select montant_marchandise = 2800 and total = 2850
    from public.commandes_vente where id = v_commande);

  update public.commandes_vente set statut = 'EN_ATTENTE',
    montant_marchandise = 3000, total = 3050 where id = v_commande;
  assert (select montant_marchandise = 3000 and total = 3050
    from public.commandes_vente where id = v_commande);
end
$test$;

rollback;
