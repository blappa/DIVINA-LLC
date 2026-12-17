-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner public.employes%rowtype;
  v_manager public.employes%rowtype;
  v_autre_manager public.employes%rowtype;
  v_publicite uuid;
  v_interdite uuid;
  v_article uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
  v_solde bigint;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select * into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  select * into strict v_autre_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and id <> v_manager.id limit 1;
  perform set_config('request.jwt.claim.sub', v_owner.auth_user_id::text, true);
  insert into public.publicites (nom, cree_par, assigned_to, nom_client)
  values ('Publicite test', v_owner.id, v_manager.id, 'Client test')
  returning id into v_publicite;
  insert into public.publicites (nom, cree_par)
  values ('Publicite privee test', v_owner.id) returning id into v_interdite;
  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article paiement test', 1000, 500, 10) returning id into v_article;
  select solde into strict v_solde from public.tresorerie_comptes where type = 'MOMO';
  perform set_config('test.owner_user', v_owner.auth_user_id::text, true);
  perform set_config('test.manager_user', v_manager.auth_user_id::text, true);
  perform set_config('test.manager_id', v_manager.id::text, true);
  perform set_config('test.autre_manager_id', v_autre_manager.id::text, true);
  perform set_config('test.publicite', v_publicite::text, true);
  perform set_config('test.interdite', v_interdite::text, true);
  perform set_config('test.article', v_article::text, true);
  perform set_config('test.code', v_code, true);
  perform set_config('test.solde', v_solde::text, true);
end
$prepare$;

set local role authenticated;
do $creation$
declare
  v_lignes jsonb := jsonb_build_array(jsonb_build_object(
    'code', current_setting('test.code'), 'quantite', 1
  ));
  v_result jsonb;
  v_brouillon jsonb;
  v_commande_brouillon uuid;
  v_commande uuid;
  v_ligne public.commandes_vente_lignes%rowtype;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.creer_commande_avec_paiement(
      'Client', '', 'Adresse', 0, v_lignes, array[]::uuid[], 'MOMO',
      current_setting('test.publicite')::uuid, '[]'::jsonb
    );
    raise exception 'Gestionnaire autorise a choisir le paiement';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.creer_commande_avec_paiement(
      'Client', '', 'Adresse', 0, v_lignes, array[]::uuid[], null,
      current_setting('test.interdite')::uuid, '[]'::jsonb
    );
    raise exception 'Publicite inaccessible autorisee';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.creer_commande_avec_paiement(
      'Client', '', 'Adresse', 0, v_lignes, array[]::uuid[], null,
      current_setting('test.publicite')::uuid, '[]'::jsonb
    );
    raise exception 'Gestionnaire obligatoire non verifie';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_commande_avec_paiement(
      'Client', '', 'Adresse', 0, v_lignes, array[gen_random_uuid()], null,
      current_setting('test.publicite')::uuid, '[]'::jsonb
    );
    raise exception 'Gestionnaire inexistant accepte';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_commande_avec_paiement(
      'Client', '', 'Adresse', 0, v_lignes,
      array[current_setting('test.manager_id')::uuid, current_setting('test.autre_manager_id')::uuid],
      null, current_setting('test.publicite')::uuid, '[]'::jsonb
    );
    raise exception 'Plusieurs gestionnaires acceptes';
  exception when invalid_parameter_value then null;
  end;
  if not exists (
    select 1 from public.get_gestionnaires_pour_commande()
    where id = current_setting('test.manager_id')::uuid
  ) then raise exception 'Gestionnaire non visible'; end if;
  v_brouillon := public.sauver_brouillon_vente(null, null, jsonb_build_object(
    'client', 'Client', 'telephone', '', 'adresse', 'Adresse',
    'frais_livraison', 0,
    'assignees', jsonb_build_array(current_setting('test.autre_manager_id')),
    'lignes', v_lignes,
    'publicite_id', current_setting('test.publicite')
  ));
  v_result := public.soumettre_brouillon_avec_paiement(
    (v_brouillon ->> 'id')::uuid, 1, '[]'::jsonb, null,
    current_setting('test.publicite')::uuid
  );
  v_commande_brouillon := (v_result ->> 'id')::uuid;
  if not exists (
    select 1 from public.get_suivi_commandes_vente()
    where commande_id = v_commande_brouillon
      and suivi @> jsonb_build_array(jsonb_build_object('id', current_setting('test.autre_manager_id')::uuid))
  ) or not exists (
    select 1 from public.brouillons_vente
    where id = (v_brouillon ->> 'id')::uuid
      and donnees -> 'assignees' = jsonb_build_array(current_setting('test.autre_manager_id'))
  ) then raise exception 'Affectation du brouillon incorrecte'; end if;
  v_result := public.creer_commande_avec_paiement(
    'Client', '', 'Adresse', 0, v_lignes, array[current_setting('test.autre_manager_id')::uuid], null,
    current_setting('test.publicite')::uuid, '[]'::jsonb
  );
  v_commande := (v_result ->> 'id')::uuid;
  if not exists (
    select 1 from public.commandes_vente
    where id = v_commande and paiement is null
      and publicite_id = current_setting('test.publicite')::uuid
      and statut = 'A_VALIDER'
  ) then raise exception 'Creation gestionnaire incorrecte'; end if;
  if not exists (
    select 1 from public.get_suivi_commandes_vente()
    where commande_id = v_commande
      and suivi @> jsonb_build_array(jsonb_build_object('id', current_setting('test.autre_manager_id')::uuid))
  ) then raise exception 'Affectation absente'; end if;
  select * into strict v_ligne from public.commandes_vente_lignes where commande_id = v_commande;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  perform public.valider_commande_avec_paiement(
    v_commande, 0,
    jsonb_build_array(jsonb_build_object(
      'id', v_ligne.id, 'code', v_ligne.code,
      'quantite', v_ligne.quantite, 'prix_unitaire', v_ligne.prix_unitaire
    )),
    array[current_setting('test.manager_id')::uuid], 'MOMO'
  );
  if not exists (select 1 from public.commandes_vente where id = v_commande and paiement = 'MOMO') then
    raise exception 'Paiement proprietaire absent';
  end if;
  if not exists (
    select 1 from public.get_suivi_commandes_vente()
    where commande_id = v_commande
      and jsonb_array_length(suivi) = 1
      and suivi @> jsonb_build_array(jsonb_build_object('id', current_setting('test.manager_id')::uuid))
  ) then raise exception 'Modification de l’affectation non appliquee'; end if;
  perform set_config('test.commande', v_commande::text, true);
end
$creation$;
reset role;

delete from public.livraisons_commandes_vente where commande_id = current_setting('test.commande')::uuid;

set local role authenticated;
do $confirmation$
declare
  v_commande uuid := current_setting('test.commande')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.confirmer_livraison_commande_vente(v_commande, 'ESPECES');
    raise exception 'Gestionnaire autorise a modifier le paiement';
  exception when insufficient_privilege then null;
  end;
  perform public.confirmer_livraison_commande_vente(v_commande, 'MOMO');
end
$confirmation$;
reset role;

do $verification$
begin
  if not exists (
    select 1 from public.commandes_vente
    where id = current_setting('test.commande')::uuid and statut = 'LIVREE' and paiement = 'MOMO'
  ) or (select quantite from public.articles where id = current_setting('test.article')::uuid) <> 9
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> current_setting('test.solde')::bigint + 1000 then
    raise exception 'Confirmation ou mouvements incorrects';
  end if;
end
$verification$;

do $ancienne_commande$
declare
  v_commande uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  insert into public.commandes_vente(
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (
    'TEST-' || gen_random_uuid()::text, public.current_employe_id(),
    'Client', 'Adresse', 'A_VALIDER', 1000, 1000
  ) returning id into v_commande;
  insert into public.commandes_vente_lignes(
    commande_id, article_id, code, produit, quantite, prix_unitaire, total
  ) values (
    v_commande, current_setting('test.article')::uuid, current_setting('test.code'),
    'Article paiement test', 1, 1000, 1000
  );
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_commande;
  delete from public.livraisons_commandes_vente where commande_id = v_commande;
  perform set_config('test.ancienne_commande', v_commande::text, true);
end
$ancienne_commande$;

set local role authenticated;
do $paiement_ancienne_commande$
declare
  v_commande uuid := current_setting('test.ancienne_commande')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.modifier_paiement_commande(v_commande, 'ESPECES');
    raise exception 'Gestionnaire autorise a choisir le paiement';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  begin
    perform public.modifier_paiement_commande(v_commande, 'INVALIDE');
    raise exception 'Mode de paiement invalide accepte';
  exception when invalid_parameter_value then null;
  end;
  perform public.modifier_paiement_commande(v_commande, 'ESPECES');
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  perform public.confirmer_livraison_commande_vente(v_commande, 'ESPECES');
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  begin
    perform public.modifier_paiement_commande(v_commande, 'MOMO');
    raise exception 'Modification du paiement apres livraison autorisee';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$paiement_ancienne_commande$;
reset role;
