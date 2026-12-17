-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_proprietaire uuid;
  v_utilisateur uuid;
  v_assigne uuid;
  v_vendeur uuid;
  v_utilisateur_vendeur uuid;
  v_article uuid;
  v_code text := 'TEST-PHOTOS-' || gen_random_uuid()::text;
  v_photo_a text := 'tests/' || gen_random_uuid()::text || '-a.jpg';
  v_photo_b text := 'tests/' || gen_random_uuid()::text || '-b.jpg';
  v_commande uuid;
  v_resultat jsonb;
  v_photos_retour jsonb;
  v_lignes jsonb;
  v_version timestamptz;
  v_ligne_ancienne uuid;
begin
  select id, auth_user_id into strict v_proprietaire, v_utilisateur
  from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null
  limit 1;
  select id into strict v_assigne from public.employes
  where actif and role in ('GESTIONNAIRE', 'VENDEUR')
  limit 1;

  perform set_config('request.jwt.claim.sub', v_utilisateur::text, true);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, image_url)
  values (v_code, 'Article test photos', 500, 200, 3, v_photo_a)
  returning id into v_article;
  insert into public.photos_articles(article_id, chemin)
  values (v_article, v_photo_b);

  v_resultat := app_private.creer_commande_vente_pour_employe(
    v_proprietaire, 'Client test', null, 'Adresse test', 0,
    jsonb_build_array(
      jsonb_build_object('code', v_code, 'quantite', 1, 'photo_commande', v_photo_a),
      jsonb_build_object('code', v_code, 'quantite', 2, 'photo_commande', v_photo_b)
    ),
    array[v_assigne]
  );
  v_commande := (v_resultat ->> 'id')::uuid;

  if (select count(*) from public.commandes_vente_lignes
      where commande_id = v_commande and article_id = v_article) <> 2
    or not exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = v_code
        and image_produit_url = v_photo_a and quantite = 1
    ) or not exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = v_code
        and image_produit_url = v_photo_b and quantite = 2
    ) or (select quantite from public.articles where id = v_article) <> 3 then
    raise exception 'Les photos, les quantités ou le stock partagé sont incorrects';
  end if;

  v_resultat := public.get_facture_commande_vente(v_commande);
  if jsonb_array_length(v_resultat -> 'lignes') <> 2
    or not exists (
      select 1 from jsonb_array_elements(v_resultat -> 'lignes') ligne
      where ligne ->> 'image_produit_url' = v_photo_a
    ) or not exists (
      select 1 from jsonb_array_elements(v_resultat -> 'lignes') ligne
      where ligne ->> 'image_produit_url' = v_photo_b
    ) then
    raise exception 'Les photos des lignes ne sont pas conservées sur le reçu';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.get_facture_commande_vente(v_commande);
    raise exception 'Un utilisateur non authentifié ne doit pas voir le reçu';
  exception when insufficient_privilege then
    null;
  end;
  perform set_config('request.jwt.claim.sub', v_utilisateur::text, true);
  select id into strict v_ligne_ancienne
  from public.commandes_vente_lignes
  where commande_id = v_commande and image_produit_url = v_photo_b;
  update public.commandes_vente_lignes set image_produit_url = null
  where id = v_ligne_ancienne;
  v_resultat := public.get_facture_commande_vente(v_commande);
  if jsonb_array_length(v_resultat -> 'lignes') <> 2
    or not exists (
      select 1 from jsonb_array_elements(v_resultat -> 'lignes') ligne
      where ligne -> 'image_produit_url' = 'null'::jsonb
    ) then
    raise exception 'Un reçu ancien sans photo doit rester accessible';
  end if;
  update public.commandes_vente_lignes set image_produit_url = v_photo_b
  where id = v_ligne_ancienne;

  select updated_at into v_version from public.commandes_vente where id = v_commande;
  select jsonb_agg(jsonb_build_object(
    'id', id, 'code', code, 'quantite', quantite,
    'prix_unitaire', prix_unitaire, 'photo_commande', v_photo_a
  )) into v_lignes
  from public.commandes_vente_lignes where commande_id = v_commande;
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client test', null, 'Adresse test', 0, v_lignes
  );
  if (select count(distinct id) from public.commandes_vente_lignes
      where commande_id = v_commande and article_id = v_article
        and image_produit_url = v_photo_a) <> 2
    or (select quantite from public.articles where id = v_article) <> 3 then
    raise exception 'Les lignes de même photo doivent rester indépendantes sans modifier le stock';
  end if;

  perform public.confirmer_livraison_commande_vente(v_commande, 'ESPECES');
  if (select quantite from public.articles where id = v_article) <> 0
    or (select count(*) from public.ventes
        where commande_vente_id = v_commande
          and article_code = v_code and image_produit_url in (v_photo_a, v_photo_b)) <> 2 then
    raise exception 'La vente doit déduire le stock commun et conserver les photos';
  end if;

  select jsonb_agg(jsonb_build_object(
    'ligne_id', id,
    'photo', format('retours/%s/%s/test.jpg', v_commande, id)
  )) into v_photos_retour
  from public.commandes_vente_lignes where commande_id = v_commande;
  perform public.demander_retour_commande_vente(v_commande, 'Test', v_photos_retour);
  perform public.terminer_impression_retour_commande_vente(v_commande);
  if (select quantite from public.articles where id = v_article) <> 3
    or (select count(*) from public.mouvements_stock
        where article_id = v_article and reference_id = v_commande
          and reference_type = 'RETOUR_COMMANDE_VENTE') <> 2 then
    raise exception 'Le retour doit réintégrer les quantités de toutes les lignes';
  end if;

  v_resultat := app_private.creer_commande_vente_pour_employe(
    v_proprietaire, 'Client test', null, 'Adresse test', 0,
    jsonb_build_array(
      jsonb_build_object('code', v_code, 'quantite', 1, 'photo_commande', v_photo_a),
      jsonb_build_object('code', v_code, 'quantite', 2, 'photo_commande', v_photo_b)
    ),
    array[v_assigne]
  );
  v_commande := (v_resultat ->> 'id')::uuid;
  insert into public.livraisons_commandes_vente(
    commande_id, affecte_par, statut, accepter_avant
  ) values (v_commande, v_proprietaire, 'EXPIREE', now() - interval '1 minute');
  perform public.annuler_commande_vente_non_livree(v_commande);
  if (select quantite from public.articles where id = v_article) <> 3
    or (select statut from public.commandes_vente where id = v_commande) <> 'ANNULEE' then
    raise exception 'L’annulation sans paiement ne doit pas modifier le stock';
  end if;

  select id, auth_user_id into strict v_vendeur, v_utilisateur_vendeur
  from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null
  limit 1;
  perform set_config('request.jwt.claim.sub', v_utilisateur_vendeur::text, true);
  update public.parametres_ventes_directes set autorisees = true where id;
  delete from public.ventes_directes_exclusions where employe_id = v_vendeur;

  v_resultat := public.creer_commande_avec_paiement(
    'Client test', null, 'Adresse test', 0,
    jsonb_build_array(
      jsonb_build_object('code', v_code, 'quantite', 1, 'photo_commande', v_photo_a),
      jsonb_build_object('code', v_code, 'quantite', 2, 'photo_commande', v_photo_b)
    ),
    array[]::uuid[], null, null, '[]'::jsonb
  );
  if v_resultat ->> 'statut' <> 'EN_ATTENTE' then
    raise exception 'Le stock disponible commun doit autoriser la vente directe';
  end if;
  v_commande := (v_resultat ->> 'id')::uuid;
  if (select count(distinct image_produit_url) from public.commandes_vente_lignes
      where commande_id = v_commande and article_id = v_article) <> 2 then
    raise exception 'Les photos ont été perdues lors de la création publique';
  end if;
  v_resultat := public.creer_commande_avec_paiement(
    'Client test', null, 'Adresse test', 0,
    jsonb_build_array(
      jsonb_build_object('code', v_code, 'quantite', 2, 'photo_commande', v_photo_a),
      jsonb_build_object('code', v_code, 'quantite', 2, 'photo_commande', v_photo_b)
    ),
    array[]::uuid[], null, null, '[]'::jsonb
  );
  if v_resultat ->> 'statut' <> 'A_VALIDER' then
    raise exception 'Le total des lignes doit être comparé au stock commun';
  end if;
end
$test$;
