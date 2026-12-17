-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_objectif uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_bon uuid;
  v_bon_json jsonb;
  v_sous1 uuid;
  v_sous2 uuid;
  v_sous3 uuid;
  v_ligne_principale uuid;
  v_ligne_sous1 uuid;
  v_ligne_sous2 uuid;
  v_ligne_sous3 uuid;
  v_code text := 'TEST-FAMILLE-' || gen_random_uuid()::text;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_version_sim text;
  v_version_bon timestamptz;
  v_statut jsonb;
  v_etat jsonb;
  v_historique jsonb;
  v_cle_interne uuid := gen_random_uuid();
  v_cle_sous1 uuid := gen_random_uuid();
  v_bloque boolean := false;
begin
  select auth_user_id, id into v_auth, v_owner
  from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null
  limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);

  insert into public.groupes(id, label)
  values (v_groupe, 'TEST-FAMILLE-' || v_groupe::text);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test famille simulations', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article, v_code, 'Test famille', 100, 100, 0, v_fournisseur);
  insert into public.photos_articles(article_id, chemin)
  values (v_article, 'test-famille-a.jpg'), (v_article, 'test-famille-b.jpg');
  insert into public.objectifs_ca(
    id, cree_par, montant_cible, debut, fin, frequence_notification, suivre
  ) values (v_objectif, v_owner, 1000, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true);
  insert into public.simulations_objectif(
    id, numero, cree_par, objectif_id, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) overriding system value values (
    v_simulation, -9223372036854775701, v_owner, v_objectif, v_groupe, 1000,
    v_jour - 1, v_jour + 9, 1000, 1000, 10
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
    fournisseur_id_snapshot
  ) values (
    v_simulation, v_article, v_code, 'Test famille', 'test-famille-a.jpg', 100, 100, 0,
    1000, 10, 7, 10, 1000, 1000, v_fournisseur
  );
  v_bon_json := public.creer_bon_fournisseur_simulation(
    v_fournisseur, v_jour,
    jsonb_build_array(jsonb_build_object(
      'code', v_code, 'quantite', 10, 'prix_devise', 100,
      'photo_commande', 'test-famille-a.jpg'
    )),
    null, v_simulation
  );
  v_bon := (v_bon_json ->> 'id')::uuid;
  select id into strict v_ligne_principale
  from public.commandes_fournisseurs_lignes where commande_id = v_bon;
  update public.tresorerie_comptes set solde = 500 where type = 'ESPECE';
  if not found then raise exception 'Compte espèces indisponible'; end if;

  execute 'set local role authenticated';
  v_sous1 := (public.creer_sous_bon_fournisseur(
    v_bon, v_cle_sous1,
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_principale, 'quantite', 2,
      'photo_url', 'test-famille-b.jpg'
    ))
  ) ->> 'id')::uuid;
  if (public.creer_sous_bon_fournisseur(
    v_bon, v_cle_sous1,
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_principale, 'quantite', 2,
      'photo_url', 'test-famille-b.jpg'
    ))
  ) ->> 'id')::uuid is distinct from v_sous1 then
    raise exception 'La reprise du sous-bon a créé une autre opération';
  end if;
  select id into strict v_ligne_sous1
  from public.commandes_fournisseurs_lignes where commande_id = v_sous1;
  if (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne_principale) is distinct from 'test-famille-a.jpg'
    or (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne_sous1) is distinct from 'test-famille-b.jpg' then
    raise exception 'Le transfert a modifié la photo de la ligne restante';
  end if;
  v_sous2 := (public.creer_sous_bon_fournisseur(
    v_bon, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_principale, 'quantite', 3))
  ) ->> 'id')::uuid;
  select id into strict v_ligne_sous2
  from public.commandes_fournisseurs_lignes where commande_id = v_sous2;
  perform public.enregistrer_reglement_fournisseur(
    v_sous1, gen_random_uuid(), 'PAIEMENT', 200, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous1, 'quantite', 2, 'montant', 200
    ))
  );
  execute 'reset role';

  execute 'set local role authenticated';
  select value into v_statut
  from public.get_bons_fournisseurs_devise() value
  where value ->> 'id' = v_bon::text;
  select value into v_etat
  from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  execute 'reset role';
  if v_statut ->> 'statut_paiement' <> 'PARTIEL'
    or (v_statut ->> 'payee')::boolean
    or (v_etat ->> 'verrouillee')::boolean
    or v_etat ->> 'statut_calcul' <> 'EN_COURS' then
    raise exception 'Paiement partiel ou verrouillage anticipé incorrect : %, %',
      v_statut, v_etat;
  end if;

  select xmin::text into v_version_sim
  from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version_bon
  from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  perform public.modifier_formulaire_simulation(
    v_simulation, v_version_sim, v_bon, v_version_bon, 900,
    v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb,
    jsonb_build_array(jsonb_build_object(
      'code', v_code, 'part_cible', 900, 'stock', 0,
      'prix_achat', 100, 'prix_vente', 100, 'a_commander', 9
    ))
  );
  execute 'reset role';
  if (select montant_cible from public.simulations_objectif where id = v_simulation) <> 900
    or (select image_url from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code) is distinct from 'test-famille-a.jpg'
    or (select sum(qte_commandee) from public.commandes_fournisseurs_lignes l
        join public.commandes_fournisseurs b on b.id = l.commande_id
        where b.id = v_bon or b.bon_principal_id = v_bon) <> 9 then
    raise exception 'Modification en cours non payée non répercutée sur simulation et bons';
  end if;

  select id into strict v_ligne_principale
  from public.commandes_fournisseurs_lignes where commande_id = v_bon;
  execute 'set local role authenticated';
  v_sous3 := (public.creer_sous_bon_fournisseur(
    v_bon, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_principale, 'quantite', 1))
  ) ->> 'id')::uuid;
  select id into strict v_ligne_sous3
  from public.commandes_fournisseurs_lignes where commande_id = v_sous3;

  perform public.enregistrer_reglement_fournisseur(
    v_sous2, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous2, 'quantite', 1, 'montant', 100
    ))
  );
  perform public.enregistrer_reglement_fournisseur(
    v_sous2, v_cle_interne, 'PAIEMENT', 100, 'INTERNE', 'ESPECE', 'ESPECE',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous2, 'quantite', 1, 'montant', 100
    ))
  );
  perform public.enregistrer_reglement_fournisseur(
    v_sous2, v_cle_interne, 'PAIEMENT', 100, 'INTERNE', 'ESPECE', 'ESPECE',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous2, 'quantite', 1, 'montant', 100
    ))
  );
  execute 'reset role';
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 400
    or (select count(*) from public.tresorerie_mouvements where cle_operation = v_cle_interne) <> 1 then
    raise exception 'Paiement interne non atomique ou doublement comptabilisé';
  end if;

  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(
    v_sous2, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous2, 'quantite', 1, 'montant', 100
    ))
  );
  perform public.enregistrer_reglement_fournisseur(
    v_sous3, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_sous3, 'quantite', 1, 'montant', 100
    ))
  );
  select id into strict v_ligne_principale
  from public.commandes_fournisseurs_lignes where commande_id = v_bon;
  perform public.enregistrer_reglement_fournisseur(
    v_bon, gen_random_uuid(), 'PAIEMENT', 300, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne_principale, 'quantite', 3, 'montant', 300
    ))
  );
  select coalesce(jsonb_agg(value), '[]'::jsonb) into v_historique
  from public.get_reglements_fournisseur(v_bon) value
  where value ->> 'type' = 'PAIEMENT';
  execute 'reset role';

  if (select sum(qte_commandee) from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs b on b.id = l.commande_id
      where b.id = v_bon or b.bon_principal_id = v_bon) <> 9
    or app_private.montant_regle_bon(v_bon) <> 900
    or not (select payee from public.commandes_fournisseurs where id = v_bon)
    or (select count(*) from jsonb_array_elements(v_historique) p) <> 6
    or (select count(*) from jsonb_array_elements(v_historique) p
        where p.value ->> 'origine' = 'INTERNE'
          and p.value ->> 'compte' = 'ESPECE'
          and p.value ->> 'reference' is not null
          and p.value ->> 'mode' = 'ESPECE'
          and p.value ->> 'auteur' is not null
          and p.value ->> 'mouvement_id' is not null) <> 1
    or (select count(*) from jsonb_array_elements(v_historique) p
        where p.value ->> 'origine' = 'EXTERNE'
          and p.value ->> 'mouvement_id' is not null) <> 0
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 400 then
    raise exception 'Règlement global, historique, quantités ou trésorerie incohérents';
  end if;

  select value into v_etat
  from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if not (v_etat ->> 'verrouillee')::boolean then
    raise exception 'La simulation payée intégralement reste modifiable';
  end if;
  select xmin::text into v_version_sim
  from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version_bon
  from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation, v_version_sim, v_bon, v_version_bon, 900,
      v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb,
      jsonb_build_array(jsonb_build_object(
        'code', v_code, 'part_cible', 900, 'stock', 0,
        'prix_achat', 100, 'prix_vente', 100, 'a_commander', 9
      ))
    );
    v_bloque := false;
  exception when object_not_in_prerequisite_state then
    v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque then
    raise exception 'Modification de simulation acceptée après paiement total';
  end if;
end
$test$;
