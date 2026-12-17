-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_owner uuid;
  v_manager uuid;
  v_fournisseur uuid;
  v_article uuid;
  v_code text := 'TEST-ARCHIVE-FILTRE-' || gen_random_uuid();
  v_bon uuid;
  v_vente uuid;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner_user) returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user) returning id into v_manager;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  insert into public.fournisseurs(nom, localisation)
    values ('Test filtre ' || gen_random_uuid(), 'ETRANGER') returning id into v_fournisseur;
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id, created_at)
    values (v_code, 'Test filtre', 1000, 600, 1, 0, v_fournisseur, '2026-12-01 10:00:00+00')
    returning id into v_article;
  insert into public.photos_articles(article_id, chemin) values (v_article, 'test-filtre.jpg');
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut)
    values ('TEST-' || gen_random_uuid(), v_fournisseur, 'ANNULEE') returning id into v_bon;
  insert into public.commandes_fournisseurs_lignes(commande_id, article_id, code, produit, qte_commandee, prix_achat)
    values (v_bon, v_article, v_code, 'Test filtre', 1, 600);
  insert into public.commandes_vente(reference, cree_par, client, adresse_livraison, statut)
    values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'ANNULEE') returning id into v_vente;
  insert into public.commandes_vente_lignes(commande_id, article_id, code, produit, quantite, prix_unitaire, total)
    values (v_vente, v_article, v_code, 'Test filtre', 1, 1000, 1000);
  insert into public.commandes_vente_assignees(commande_id, employe_id) values (v_vente, v_manager);
  perform set_config('test.stock_owner', v_owner_user::text, true);
  perform set_config('test.stock_manager', v_manager_user::text, true);
  perform set_config('test.stock_article', v_article::text, true);
  perform set_config('test.stock_code', v_code, true);
  perform set_config('test.stock_fournisseur', v_fournisseur::text, true);
  perform set_config('test.stock_bon', v_bon::text, true);
  perform set_config('test.stock_vente', v_vente::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_ligne record;
  v_code text := current_setting('test.stock_code');
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_owner'), true);
  select * into v_ligne from public.get_articles_stock(false) where code = v_code;
  if v_ligne.fournisseur_id is distinct from current_setting('test.stock_fournisseur')::uuid
    or v_ligne.fournisseur_localisation <> 'ETRANGER'
    or v_ligne.prix_achat_usd <> 1
    or v_ligne.nombre_photos <> 1
    or v_ligne.created_at <> '2026-12-01 10:00:00+00'::timestamptz then
    raise exception 'Métadonnées de filtrage incorrectes';
  end if;
  perform public.archiver_article(v_code);
  if not exists (select 1 from public.get_articles_stock(true) where code = v_code) then
    raise exception 'Article absent des archives';
  end if;
  perform public.restaurer_article(v_code);
  if not exists (select 1 from public.get_articles_stock(false) where code = v_code) then
    raise exception 'Article non réactivé';
  end if;
  perform public.archiver_article(v_code);
  perform public.supprimer_article_definitivement(v_code);
  if exists (select 1 from public.get_articles_stock(true) where code = v_code) then
    raise exception 'Article supprimé encore visible dans les archives';
  end if;
  begin
    perform public.restaurer_article(v_code);
    raise exception 'Restauration manuelle d’un article définitivement supprimé acceptée';
  exception when no_data_found then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_manager'), true);
  begin
    perform public.get_articles_stock(true);
    raise exception 'Archives exposées au gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;

update public.commandes_fournisseurs set statut = 'EN_ATTENTE'
where id = current_setting('test.stock_bon')::uuid;
update public.commandes_vente set statut = 'EN_ATTENTE'
where id = current_setting('test.stock_vente')::uuid;

set local role authenticated;
do $test$
declare
  v_code text := current_setting('test.stock_code');
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_manager'), true);
  perform public.scanner_commande_vente(current_setting('test.stock_vente')::uuid, v_code);
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_owner'), true);
  perform public.receptionner_ligne_commande(current_setting('test.stock_bon')::uuid, v_code);
  perform public.terminer_reception_commande(current_setting('test.stock_bon')::uuid, false);
  if not exists (select 1 from public.get_articles_stock(false) where code = v_code and quantite = 1) then
    raise exception 'Réception sans réactivation de l’article';
  end if;
  perform public.confirmer_livraison_commande_vente(current_setting('test.stock_vente')::uuid, 'ESPECES');
  if not exists (select 1 from public.get_articles_stock(false) where code = v_code and quantite = 0) then
    raise exception 'Vente liée non finalisée';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_manager'), true);
  if exists (select 1 from public.get_articles_stock(false) where code = v_code
      and (prix_achat is not null or prix_achat_usd is not null)) then
    raise exception 'Prix d’achat exposé au gestionnaire';
  end if;
end
$test$;
reset role;

set local role authenticated;
do $test$
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_owner'), true);
  perform public.archiver_article(current_setting('test.stock_code'));
  perform public.supprimer_article_definitivement(current_setting('test.stock_code'));
end
$test$;
reset role;

update public.commandes_vente set statut = 'IMPRESSION_CODE_BARRE'
where id = current_setting('test.stock_vente')::uuid;
update public.commandes_vente_lignes set photo_retour_url = 'test-retour.jpg'
where commande_id = current_setting('test.stock_vente')::uuid;

set local role authenticated;
do $test$
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.stock_owner'), true);
  perform public.terminer_impression_retour_commande_vente(current_setting('test.stock_vente')::uuid);
  if not exists (
    select 1 from public.get_articles_stock(false)
    where code = current_setting('test.stock_code') and quantite = 1
  ) then
    raise exception 'Retour sans réactivation de l’article supprimé';
  end if;
end
$test$;
reset role;

do $test$
begin
  if not exists (select 1 from public.commandes_fournisseurs_lignes
    where article_id = current_setting('test.stock_article')::uuid)
    or not exists (select 1 from public.commandes_vente_lignes
      where article_id = current_setting('test.stock_article')::uuid) then
    raise exception 'Documents liés perdus';
  end if;
end
$test$;
