-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article1 uuid := gen_random_uuid();
  v_article2 uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_ligne1 uuid := gen_random_uuid();
  v_ligne2 uuid := gen_random_uuid();
  v_sous uuid;
  v_ligne_sous uuid;
  v_paiement_remboursable uuid;
  v_code1 text := 'TEST-SYNC-A-' || gen_random_uuid()::text;
  v_code2 text := 'TEST-SYNC-B-' || gen_random_uuid()::text;
  v_version timestamptz;
  v_version_perimee timestamptz;
  v_version_sim text;
  v_bloque boolean;
  v_lignes_formulaire jsonb;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.groupes(id, label) values (v_autre_groupe, 'TEST-' || v_autre_groupe::text);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, 'Test sync', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article1, v_code1, 'Test A', 200, 100, 0, v_fournisseur),
         (v_article2, v_code2, 'Test B', 200, 100, 0, v_fournisseur);
  insert into public.photos_articles(article_id, chemin)
  values (v_article1, 'test-sync-a.jpg'), (v_article1, 'test-sync-b.jpg'),
    (v_article1, 'test-sync-c.jpg');
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation, -9223372036854775702, v_owner, v_groupe, 1800, v_jour - 1,
    v_jour + 9, 900, 1800, 9, true
  );
  perform set_config('app_private.synchro_bon_simulation', 'on', true);
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_simulation, v_article1, v_code1, 'Test A', 'test-sync-a.jpg', 100, 200, 0, 1000, 5, 3, 5, 500, 1000),
    (v_simulation, v_article2, v_code2, 'Test B', null, 100, 200, 0, 800, 4, 3, 4, 400, 800);
  perform set_config('app_private.synchro_bon_simulation', '', true);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, simulation_id, devise, total, total_devise
  ) values (v_bon, 'TEST-' || v_bon::text, v_fournisseur, v_owner, v_groupe, v_simulation, 'FCFA', 900, 900);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values
    (v_ligne1, v_bon, v_article1, v_code1, 'Test A', 5, 100, 100),
    (v_ligne2, v_bon, v_article2, v_code2, 'Test B', 4, 100, 100);
  execute 'set local role authenticated';
  v_sous := (public.creer_sous_bon_fournisseur(v_bon, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne1, 'quantite', 2, 'photo_url', 'test-sync-b.jpg'
    ))) ->> 'id')::uuid;
  execute 'reset role';
  select id into strict v_ligne_sous from public.commandes_fournisseurs_lignes where commande_id = v_sous;
  if (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne1) is distinct from 'test-sync-a.jpg'
    or (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne_sous) is distinct from 'test-sync-b.jpg' then
    raise exception 'Le transfert a modifié la photo d’une autre ligne';
  end if;
  select updated_at into v_version_perimee from public.commandes_fournisseurs where id = v_sous;
  execute 'set local role authenticated';
  v_version := public.modifier_photos_bon_fournisseur(v_sous, v_version_perimee,
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_sous, 'photo_url', 'test-sync-c.jpg')));
  v_bloque := false;
  begin
    perform public.modifier_photos_bon_fournisseur(v_sous, v_version_perimee,
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_sous, 'photo_url', 'test-sync-b.jpg')));
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque
    or (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne1) is distinct from 'test-sync-a.jpg'
    or (select photo_commande_url from public.commandes_fournisseurs_lignes
      where id = v_ligne_sous) is distinct from 'test-sync-c.jpg' then
    raise exception 'Photo d’une autre ligne modifiée ou version périmée acceptée';
  end if;
  execute 'set local role authenticated';
  perform public.modifier_photos_bon_fournisseur(v_sous, v_version,
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_sous, 'photo_url', 'test-sync-b.jpg')));
  execute 'reset role';
  begin
    select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
    execute 'set local role authenticated';
    perform public.modifier_bon_fournisseur(v_bon, v_version, jsonb_build_array(
      jsonb_build_object('id', v_ligne2, 'code', v_code2, 'quantite', 4, 'prix_devise', 100)
    ));
    execute 'reset role';
    if (select a_commander from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code1) is distinct from 2
      or (select quantite from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code1) is distinct from 2
      or (select montant_cible from public.simulations_objectif
        where id = v_simulation) is distinct from 1200
      or (select photo_commande_url from public.commandes_fournisseurs_lignes
        where id = v_ligne_sous) is distinct from 'test-sync-b.jpg' then
      raise exception 'Suppression partielle incorrecte pour les lignes de même article';
    end if;
    raise exception using errcode = 'ZX001', message = 'Annulation du cas de suppression';
  exception when sqlstate 'ZX001' then
    null;
  end;
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_sous, gen_random_uuid(), 'PAIEMENT',
    100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_sous, 'quantite', 1, 'montant', 100)));
  execute 'reset role';
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  v_bloque := false;
  execute 'set local role authenticated';
  begin
    perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
      1200, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, jsonb_build_array(
        jsonb_build_object('code', v_code1, 'part_cible', 400, 'stock', 0,
          'prix_achat', 101, 'prix_vente', 200, 'a_commander', 2),
        jsonb_build_object('code', v_code2, 'part_cible', 800, 'stock', 0,
          'prix_achat', 100, 'prix_vente', 200, 'a_commander', 4)
      ));
  exception when invalid_parameter_value then v_bloque := true;
  end;
  if not v_bloque then
    raise exception 'Prix différent accepté pour un article présent uniquement dans le sous-bon';
  end if;
  perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
    1800, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, jsonb_build_array(
      jsonb_build_object('code', v_code1, 'part_cible', 1000, 'stock', 0,
        'prix_achat', 100, 'prix_vente', 200, 'a_commander', 5),
      jsonb_build_object('code', v_code2, 'part_cible', 800, 'stock', 0,
        'prix_achat', 120, 'prix_vente', 200, 'a_commander', 4)
    ));
  execute 'reset role';
  if (select prix_devise from public.commandes_fournisseurs_lignes where id = v_ligne2) <> 120
    or (select prix_achat from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code2) <> 120 then
    raise exception 'Prix manuel non répercuté dans le bon et la simulation';
  end if;
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  v_lignes_formulaire := jsonb_build_array(
    jsonb_build_object('code', v_code1, 'part_cible', 1400, 'stock', 0,
      'prix_achat', 100, 'prix_vente', 200, 'a_commander', 7),
    jsonb_build_object('code', v_code2, 'part_cible', 800, 'stock', 0,
      'prix_achat', 100, 'prix_vente', 200, 'a_commander', 4)
  );
  execute 'set local role authenticated';
  perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
    2200, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, v_lignes_formulaire);
  execute 'reset role';
  if (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne1) <> 5
    or (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne_sous) <> 2
    or (select a_commander from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code1) <> 7
    or (select montant_cible from public.simulations_objectif where id = v_simulation) <> 2200 then
    raise exception 'Modification de simulation et conservation des sous-bons incorrectes';
  end if;
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  v_bloque := false;
  execute 'set local role authenticated';
  begin
    perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
      1000, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, jsonb_build_array(
        jsonb_build_object('code', v_code1, 'part_cible', 200, 'stock', 0,
          'prix_achat', 100, 'prix_vente', 200, 'a_commander', 1),
        jsonb_build_object('code', v_code2, 'part_cible', 800, 'stock', 0,
          'prix_achat', 100, 'prix_vente', 200, 'a_commander', 4)
      ));
  exception when invalid_parameter_value then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Quantité inférieure aux sous-bons acceptée'; end if;
  perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
    1800, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, jsonb_build_array(
      jsonb_build_object('code', v_code1, 'part_cible', 1000, 'stock', 0,
        'prix_achat', 100, 'prix_vente', 200, 'a_commander', 5),
      jsonb_build_object('code', v_code2, 'part_cible', 800, 'stock', 0,
        'prix_achat', 100, 'prix_vente', 200, 'a_commander', 4)
    ));
  execute 'reset role';
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  perform public.modifier_bon_fournisseur(v_bon, v_version, jsonb_build_array(
    jsonb_build_object('id', v_ligne1, 'code', v_code1, 'quantite', 1, 'prix_devise', 100),
    jsonb_build_object('id', v_ligne2, 'code', v_code2, 'quantite', 4, 'prix_devise', 100)
  ));
  execute 'reset role';
  if (select a_commander from public.simulations_objectif_lignes
      where simulation_id = v_simulation and code = v_code1) <> 3
    or (select montant_cible from public.simulations_objectif where id = v_simulation) <> 1400 then
    raise exception 'Quantités de la famille ou objectif après modification du principal incorrects';
  end if;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_sous;
  execute 'set local role authenticated';
  perform public.modifier_bon_fournisseur(v_sous, v_version, jsonb_build_array(
    jsonb_build_object('id', v_ligne_sous, 'code', v_code1, 'quantite', 1, 'prix_devise', 100)
  ));
  execute 'reset role';
  if (select montant_cible from public.simulations_objectif where id = v_simulation) <> 1200 then
    raise exception 'Modification du sous-bon non répercutée';
  end if;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  perform public.modifier_bon_fournisseur(v_bon, v_version, jsonb_build_array(
    jsonb_build_object('id', v_ligne1, 'code', v_code1, 'quantite', 1, 'prix_devise', 100)
  ));
  execute 'reset role';
  if exists (select 1 from public.simulations_objectif_lignes where simulation_id = v_simulation and code = v_code2)
    or (select montant_cible from public.simulations_objectif where id = v_simulation) <> 400 then
    raise exception 'Suppression de l’article non répercutée sur l’objectif';
  end if;
  execute 'set local role authenticated';
  if not exists (
    select 1 from public.get_modifications_bon_fournisseur(v_bon) h
    where h ->> 'bon_id' = v_sous::text and h ->> 'operation' = 'UPDATE'
      and (h -> 'avant' ->> 'qte_commandee')::integer = 2
      and (h -> 'apres' ->> 'qte_commandee')::integer = 1
  ) or not exists (
    select 1 from public.get_modifications_bon_fournisseur(v_bon) h
    where h ->> 'bon_id' = v_bon::text and h ->> 'operation' = 'DELETE'
      and h -> 'avant' ->> 'code' = v_code2
  ) then
    raise exception 'Historique des modifications de la famille incomplet';
  end if;
  execute 'reset role';
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  v_bloque := false;
  begin
    perform public.definir_groupe_simulation_versionne(
      v_simulation, v_autre_groupe, 'version-perimee', v_bon, v_version);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Version périmée acceptée pour le changement de groupe'; end if;
  perform public.definir_groupe_simulation_versionne(
    v_simulation, v_autre_groupe, v_version_sim, v_bon, v_version);
  execute 'reset role';
  if (select groupe_id from public.simulations_objectif where id = v_simulation) <> v_autre_groupe
    or (select groupe_id from public.commandes_fournisseurs where id = v_bon) <> v_autre_groupe
    or (select groupe_id from public.commandes_fournisseurs where id = v_sous) <> v_autre_groupe then
    raise exception 'Le changement de groupe n’a pas été propagé à la famille';
  end if;
  execute 'set local role authenticated';
  perform public.receptionner_ligne_commande(v_sous, v_code1);
  if (public.get_simulation_edition(v_simulation) -> 'stocks_recus' ->> v_code1)::integer
    is distinct from 0 then
    raise exception 'Le stock initial de l’article reçu dans le sous-bon est perdu';
  end if;
  v_paiement_remboursable := gen_random_uuid();
  perform public.enregistrer_reglement_fournisseur(v_bon, v_paiement_remboursable, 'PAIEMENT',
    100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1, 'montant', 100)));
  execute 'reset role';
  v_bloque := false;
  begin
    update public.simulations_objectif set fin = fin + 1 where id = v_simulation;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then
    raise exception 'Une simulation entièrement payée peut être prolongée directement';
  end if;
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  v_bloque := false;
  begin
    perform public.definir_groupe_simulation_versionne(
      v_simulation, v_groupe, v_version_sim, v_bon, v_version);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Changement de groupe accepté après paiement global'; end if;
  execute 'reset role';
  execute 'set local role authenticated';
  perform public.rembourser_reglement_fournisseur(
    v_paiement_remboursable, gen_random_uuid(), 100, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1, 'montant', 100))
  );
  execute 'reset role';
  select xmin::text into v_version_sim from public.simulations_objectif where id = v_simulation;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  execute 'set local role authenticated';
  perform public.modifier_formulaire_simulation(v_simulation, v_version_sim, v_bon, v_version,
    400, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true, '{}'::jsonb, jsonb_build_array(
      jsonb_build_object('code', v_code1, 'part_cible', 400, 'stock', 0,
        'prix_achat', 100, 'prix_vente', 200, 'a_commander', 2)
    ));
  execute 'reset role';
end
$test$;