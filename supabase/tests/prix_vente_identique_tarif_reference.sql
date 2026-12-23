begin;
do $test$
declare
  vendeur public.employes%rowtype;
  v_article_id uuid;
  code_test text := 'TEST-PRIX-' || gen_random_uuid();
  v_commande_id uuid;
  resultat jsonb;
  prix_standard integer;
begin
  select * into strict vendeur from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null
  limit 1;

  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (code_test, 'Article prix standard', 1000, 100, 20)
  returning id into v_article_id;
  insert into public.promotions (article_id, remise_pourcentage)
  values (v_article_id, 10);
  select round(prix_vente::numeric * (100 - app_private.remise_article(id)) / 100)::integer
  into prix_standard from public.articles where id = v_article_id;

  perform set_config('request.jwt.claim.sub', vendeur.auth_user_id::text, true);
  resultat := public.creer_commande_avec_paiement(
    'Client prix standard', null, 'Adresse', 0,
    jsonb_build_array(jsonb_build_object(
      'code', code_test, 'quantite', 1, 'prix_recu_client', prix_standard
    )), '{}', null, null, '[]');
  v_commande_id := (resultat ->> 'id')::uuid;

  assert (select prix_propose is null and prix_recu_client = prix_unitaire
      and prix_unitaire = prix_standard
    from public.commandes_vente_lignes where commande_id = v_commande_id);

  resultat := public.creer_commande_avec_paiement(
    'Client autre prix', null, 'Adresse', 0,
    jsonb_build_array(jsonb_build_object(
      'code', code_test, 'quantite', 1, 'prix_recu_client', prix_standard + 50
    )), '{}', null, null, '[]');
  v_commande_id := (resultat ->> 'id')::uuid;
  assert (select prix_propose = prix_standard + 50
      and prix_recu_client = prix_standard + 50
      and prix_unitaire = prix_standard
    from public.commandes_vente_lignes where commande_id = v_commande_id);
end
$test$;
rollback;
