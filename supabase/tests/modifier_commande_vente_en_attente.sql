-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_owner_user uuid;
  v_vendeur uuid;
  v_vendeur_user uuid;
  v_manager_user uuid;
  v_article uuid;
  v_article_ajoute uuid;
  v_commande uuid;
  v_ligne uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
  v_code_ajoute text := 'TEST-' || gen_random_uuid()::text;
  v_version timestamptz;
  v_lignes jsonb;
begin
  select id, auth_user_id into strict v_owner, v_owner_user from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select id, auth_user_id into strict v_vendeur, v_vendeur_user from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_manager_user from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test modification', 900, 200, 10)
  returning id into v_article;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code_ajoute, 'Article test ajouté', 500, 100, 10)
  returning id into v_article_ajoute;
  insert into public.commandes_vente(
    reference, cree_par, client, client_telephone, adresse_livraison,
    statut, total, montant_marchandise, frais_livraison
  ) values (v_code, v_vendeur, 'Client initial', '123', 'Adresse',
    'A_VALIDER', 1250, 1200, 50)
  returning id, updated_at into v_commande, v_version;
  insert into public.commandes_vente_lignes(
    commande_id, article_id, code, produit, quantite, prix_unitaire, total,
    photo_proposition_url, photo_selection_client_url
  ) values (v_commande, v_article, v_code, 'Article test modification', 2, 600, 1200,
    'proposition-test', 'selection-test') returning id into v_ligne;
  v_lignes := jsonb_build_array(jsonb_build_object(
    'code', v_code, 'quantite', 3, 'prix_unitaire', 600
  ));

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    perform public.modifier_commande_vente_en_attente(
      v_commande, v_version, 'Autre', '123', 'Adresse', 50, v_lignes
    );
    raise exception 'Modification de la commande d’autrui acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_vendeur_user::text, true);
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 50, v_lignes
  );
  if not exists (
    select 1 from public.commandes_vente
    where id = v_commande and reference = v_code and client = 'Client modifié'
      and client_telephone = '456' and adresse_livraison = 'Nouvelle adresse'
      and statut = 'A_VALIDER' and total = 1850 and cree_par = v_vendeur
  ) or not exists (
    select 1 from public.commandes_vente_lignes
    where id = v_ligne and quantite = 3 and prix_unitaire = 600 and total = 1800
      and photo_proposition_url = 'proposition-test'
      and photo_selection_client_url = 'selection-test'
  ) then
    raise exception 'Données ou identité de la commande non conservées';
  end if;
  begin
    perform public.modifier_commande_vente_en_attente(
      v_commande, v_version, 'Ancienne version', '123', 'Adresse', 50, v_lignes
    );
    raise exception 'Une modification obsolète a été acceptée';
  exception when serialization_failure then null;
  end;
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  begin
    perform public.modifier_commande_vente_en_attente(
      v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 50,
      jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 3, 'prix_unitaire', 1))
    );
    raise exception 'Prix modifié par un vendeur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 60,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700))
  );
  if not exists (select 1 from public.commandes_vente
      where id = v_commande and total = 1460 and frais_livraison = 60)
    or not exists (select 1 from public.commandes_vente_lignes
      where id = v_ligne and prix_unitaire = 700 and quantite = 2) then
    raise exception 'Modification du prix par le propriétaire incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', v_vendeur_user::text, true);
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  begin
    perform public.modifier_commande_vente_en_attente(
      v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 60,
      jsonb_build_array(
        jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700),
        jsonb_build_object('code', v_code_ajoute, 'quantite', 1, 'prix_unitaire', 1)
      )
    );
    raise exception 'Prix du nouvel article modifié par un vendeur';
  exception when insufficient_privilege then null;
  end;
  update public.articles set actif = false where id = v_article;
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 60,
    jsonb_build_array(
      jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700),
      jsonb_build_object('code', v_code_ajoute, 'quantite', 1, 'prix_unitaire', 500)
    )
  );
  if not exists (select 1 from public.commandes_vente where id = v_commande and total = 1960)
    or not exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and article_id = v_article_ajoute and prix_unitaire = 500)
    or not exists (select 1 from public.commandes_vente_lignes
      where id = v_ligne and photo_proposition_url = 'proposition-test') then
    raise exception 'Ajout ou conservation d’un article historique incorrect';
  end if;
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client modifié', '456', 'Nouvelle adresse', 60,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700))
  );
  if exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and article_id = v_article_ajoute)
    or not exists (select 1 from public.commandes_vente
      where id = v_commande and total = 1460) then
    raise exception 'Suppression d’un article incorrecte';
  end if;
  update public.articles set actif = true where id = v_article;
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_commande;
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  perform set_config('request.jwt.claim.sub', v_vendeur_user::text, true);
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client en attente', '456', 'Nouvelle adresse', 60,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700))
  );
  if not exists (select 1 from public.commandes_vente
      where id = v_commande and statut = 'EN_ATTENTE' and client = 'Client en attente')
    or exists (select 1 from public.livraisons_commandes_vente
      where commande_id = v_commande) then
    raise exception 'La commande en attente ou l’absence d’offre automatique est incorrecte';
  end if;
  perform public.proposer_commande_a_tous_livreurs(v_commande);
  if not exists (select 1 from public.livraisons_commandes_vente
      where commande_id = v_commande and statut = 'A_ACCEPTER' and livreur_id is null) then
    raise exception 'L’envoi manuel aux livreurs a échoué';
  end if;
  update public.livraisons_commandes_vente
    set statut = 'EN_COURS', livreur_id = v_owner where commande_id = v_commande;
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  begin
    perform public.modifier_commande_vente_en_attente(
      v_commande, v_version, 'Client refusé', '456', 'Nouvelle adresse', 60,
      jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 2, 'prix_unitaire', 700))
    );
    raise exception 'Une commande prise en charge a été modifiée';
  exception when object_not_in_prerequisite_state then null;
  end;
  if (select client from public.commandes_vente where id = v_commande) <> 'Client en attente' then
    raise exception 'Un échec de modification a changé la commande';
  end if;
end
$test$;
