-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_other_user uuid := gen_random_uuid();
  v_owner uuid;
  v_manager uuid;
  v_ad uuid;
  v_order uuid;
  v_article uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user), (v_other_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner_user) returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user) returning id into v_manager;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Autre', 'GESTIONNAIRE', v_other_user);
  insert into public.publicites(nom, cree_par) values ('Test', v_manager) returning id into v_ad;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test', 100, 50, 10) returning id into v_article;
  insert into public.commandes_vente(
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise, publicite_id
  ) values (
    'TEST-' || gen_random_uuid()::text, v_manager, 'Client test', 'Adresse test',
    'A_VALIDER', 200, 200, v_ad
  ) returning id into v_order;
  insert into public.commandes_vente_lignes(
    commande_id, article_id, code, produit, quantite, prix_unitaire, total
  ) values
    (v_order, v_article, v_code, 'Article test', 1, 100, 100),
    (v_order, v_article, v_code, 'Article test', 1, 100, 100);
  perform set_config('test.ad', v_ad::text, true);
  perform set_config('test.owner_user', v_owner_user::text, true);
  perform set_config('test.manager_user', v_manager_user::text, true);
  perform set_config('test.other_user', v_other_user::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_ad uuid := current_setting('test.ad')::uuid;
begin
  if has_function_privilege('anon', 'public.get_commandes_vente_by_publicite(uuid,integer,integer)', 'execute')
    or has_function_privilege('anon', 'public.count_commandes_vente_by_publicite(uuid)', 'execute') then
    raise exception 'Lecture des commandes de publicité autorisée aux anonymes';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if public.count_commandes_vente_by_publicite(v_ad) <> 1
    or not exists (
      select 1 from public.get_commandes_vente_by_publicite(v_ad, 5, 0)
      where client_nom = 'Client test' and total = 200 and articles_count = 2
    )
    or exists (select 1 from public.get_commandes_vente_by_publicite(v_ad, 5, 1)) then
    raise exception 'Lecture ou pagination des commandes de la publicité incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  if public.count_commandes_vente_by_publicite(v_ad) <> 1
    or (select count(*) from public.get_commandes_vente_by_publicite(v_ad, 5, 0)) <> 1 then
    raise exception 'Commandes de publicité invisibles au propriétaire';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.other_user'), true);
  if public.count_commandes_vente_by_publicite(v_ad) <> 0
    or exists (select 1 from public.get_commandes_vente_by_publicite(v_ad, 5, 0)) then
    raise exception 'Commandes visibles pour une publicité inaccessible';
  end if;
end
$test$;
reset role;
