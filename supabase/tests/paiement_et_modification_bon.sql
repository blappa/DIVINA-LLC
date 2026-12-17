-- À exécuter dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_employe uuid;
  v_fournisseur uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_objectif uuid := gen_random_uuid();
  v_bon uuid;
  v_version timestamptz;
  v_initial timestamptz;
  v_auth_gestionnaire uuid := gen_random_uuid();
  v_lignes jsonb := '[
    {"code":"TEST-PAY-A","quantite":8,"prix_devise":"1.5"},
    {"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}
  ]';
begin
  if has_function_privilege('anon', 'public.modifier_bon_fournisseur(uuid,timestamptz,jsonb)', 'execute')
    or has_function_privilege('anon', 'public.marquer_bon_fournisseur_paye(uuid)', 'execute')
    or has_function_privilege('authenticated', 'app_private.decaler_simulation_bon(uuid,date)', 'execute')
    or has_function_privilege('authenticated', 'app_private.modifier_bon_fournisseur_avant_verrouillage_reception(uuid,timestamptz,jsonb)', 'execute')
    or has_function_privilege('authenticated', 'app_private.modifier_bon_fournisseur_sans_recalcul(uuid,timestamptz,jsonb)', 'execute') then
    raise exception 'Permissions de fonctions trop larges';
  end if;
  select auth_user_id, id into v_auth, v_employe from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into auth.users(id) values (v_auth_gestionnaire);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_auth_gestionnaire);
  perform public.definir_taux_change_usd(600);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, 'Test paiement', 'ETRANGER');
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values ('TEST-PAY-A', 'A', 100, 600, 1, 2, v_fournisseur),
         ('TEST-PAY-B', 'B', 200, 1200, 2, 3, v_fournisseur),
         ('TEST-PAY-C', 'C', 2147483647, 600, 1, 0, v_fournisseur);
  insert into public.objectifs_ca(id, cree_par, montant_cible, debut, fin, frequence_notification, suivre)
  values (v_objectif, v_employe, 1000, current_date, current_date + 6, 'QUOTIDIENNE', true);
  insert into public.simulations_objectif(
    id, cree_par, objectif_id, montant_cible, debut, fin, cout_achat_total, revenu_prevu_total, quantite_totale
  ) values (v_simulation, v_employe, v_objectif, 1000, current_date, current_date + 6, 6000, 1000, 10);
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_simulation, 'TEST-PAY-A', 'A', 600, 100, 2, 1000, 10, 10, 8, 6000, 1000);
  v_bon := (public.creer_bon_fournisseur_simulation(
    v_fournisseur, current_date + 1,
    '[{"code":"TEST-PAY-A","quantite":5,"prix_usd":1}]', null, v_simulation
  ) ->> 'id')::uuid;
  if (select payee from public.commandes_fournisseurs where id = v_bon)
    or (select (value ->> 'verrouillee')::boolean from public.get_simulations_objectif_statuts() as value
      where value ->> 'id' = v_simulation::text)
    or not exists (select 1 from public.simulations_objectif_lignes
      where simulation_id = v_simulation and a_commander = 5 and quantite = 7
        and part_cible = 700 and cout_total = 4200 and revenu_prevu = 700 and par_semaine = 7)
    or (select montant_cible from public.objectifs_ca where id = v_objectif) <> 700 then
    raise exception 'État initial ou synchronisation du bon incorrects';
  end if;
  perform public.marquer_bon_fournisseur_paye(v_bon);
  if not (select payee from public.commandes_fournisseurs where id = v_bon)
    or not (select (value ->> 'verrouillee')::boolean from public.get_simulations_objectif_statuts() as value
      where value ->> 'id' = v_simulation::text) then
    raise exception 'Le paiement doit verrouiller la simulation';
  end if;
  select updated_at into v_initial from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_bon_fournisseur(v_bon, v_initial, v_lignes);
  if not (select payee from public.commandes_fournisseurs where id = v_bon)
    or not exists (select 1 from public.commandes_fournisseurs
      where id = v_bon and total_devise = 16 and total = 9600)
    or not exists (select 1 from public.simulations_objectif_lignes
      where simulation_id = v_simulation and code = 'TEST-PAY-A'
        and quantite = 10 and part_cible = 1000 and a_commander = 8
        and prix_achat = 900 and prix_achat_usd_snapshot = 1.5 and cout_total = 9000)
    or not exists (select 1 from public.simulations_objectif_lignes
      where simulation_id = v_simulation and code = 'TEST-PAY-B'
        and quantite = 5 and part_cible = 1000 and a_commander = 2
        and cout_total = 6000 and revenu_prevu = 1000 and par_semaine = 5)
    or not exists (select 1 from public.simulations_objectif
      where id = v_simulation and cout_achat_total = 15000 and revenu_prevu_total = 2000
        and montant_cible = 2000 and quantite_totale = 15)
    or (select (value ->> 'cout_achat_usd')::numeric from public.get_simulations_objectif_statuts() as value
      where value ->> 'id' = v_simulation::text) <> 25
    or (select montant_cible from public.objectifs_ca where id = v_objectif) <> 2000 then
    raise exception 'Paiement, quantités ou totaux désynchronisés';
  end if;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_initial, v_lignes);
    raise exception 'Une version périmée a été acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_bon_fournisseur(v_bon, v_version, jsonb_build_array(v_lignes -> 0));
  if not exists (select 1 from public.simulations_objectif_lignes
    where simulation_id = v_simulation and code = 'TEST-PAY-B'
      and a_commander = 0 and quantite = 3 and part_cible = 600
      and revenu_prevu = 600 and cout_total = 3600 and par_semaine = 3)
    or (select montant_cible from public.objectifs_ca where id = v_objectif) <> 1600
    or not (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Suppression ou statut payé incorrect';
  end if;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_version,
      '[{"code":"TEST-PAY-A","quantite":8,"prix_devise":"1.5"},{"code":"TEST-PAY-C","quantite":1,"prix_devise":"1"}]');
    raise exception 'Un objectif trop élevé a été accepté';
  exception when numeric_value_out_of_range then null;
  end;
  if exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-PAY-C')
    or exists (select 1 from public.simulations_objectif_lignes
      where simulation_id = v_simulation and code = 'TEST-PAY-C')
    or (select montant_cible from public.objectifs_ca where id = v_objectif) <> 1600 then
    raise exception 'Le dépassement de capacité doit annuler toute la modification';
  end if;
  delete from app_private.taux_change_usd where id;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_bon_fournisseur(v_bon, v_version, v_lignes);
  if not exists (select 1 from public.commandes_fournisseurs_lignes
    where commande_id = v_bon and code = 'TEST-PAY-B' and prix_achat = 1200) then
    raise exception 'Le prix FCFA connu du catalogue doit être conservé sans taux courant';
  end if;
  perform public.definir_taux_change_usd(600);
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_bon_fournisseur(v_bon, v_version,
    '[{"code":"TEST-PAY-A","quantite":98,"prix_devise":"1.5"},{"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}]');
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  begin
    perform public.modifier_bon_petite_quantite(v_bon, v_version,
      '[{"code":"TEST-PAY-A","quantite":97,"prix_devise":"1.5"},{"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}]',
      (now() at time zone 'Africa/Douala')::date - 1);
    raise exception 'Une date passée a été acceptée';
  exception when invalid_parameter_value then null;
  end;
  if not exists (select 1 from public.commandes_fournisseurs_lignes
    where commande_id = v_bon and code = 'TEST-PAY-A' and qte_commandee = 98) then
    raise exception 'Échec de date non atomique';
  end if;
  perform public.modifier_bon_petite_quantite(v_bon, v_version,
    '[{"code":"TEST-PAY-A","quantite":97,"prix_devise":"1.5"},{"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}]',
    (now() at time zone 'Africa/Douala')::date + 4);
  if not exists (select 1 from public.simulations_objectif
    where id = v_simulation and debut = (now() at time zone 'Africa/Douala')::date + 4
      and fin = (now() at time zone 'Africa/Douala')::date + 10)
    or not (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Date ou paiement perdu après franchissement du seuil';
  end if;
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_bon_fournisseur(v_bon, v_version, v_lignes);
  perform public.receptionner_ligne_commande(v_bon, 'TEST-PAY-A');
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_version, '[{"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}]');
    raise exception 'Suppression d’un article reçu acceptée';
  exception when invalid_parameter_value then null;
  end;
  if not exists (select 1 from public.commandes_fournisseurs_lignes
    where commande_id = v_bon and code = 'TEST-PAY-A' and qte_commandee = 8 and qte_recue = 1) then
    raise exception 'La modification refusée n’est pas atomique';
  end if;
  perform public.terminer_reception_commande(v_bon, true);
  select updated_at into v_version from public.commandes_fournisseurs where id = v_bon;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_version, v_lignes);
    raise exception 'La modification d’un bon reçu a été acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_version,
      '[{"code":"TEST-PAY-A","quantite":9,"prix_devise":"1.5"},{"code":"TEST-PAY-B","quantite":2,"prix_devise":"2"}]');
    raise exception 'Une réception terminée a été augmentée';
  exception when object_not_in_prerequisite_state then null;
  end;
  if not (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Le bon doit rester payé après modification';
  end if;
  perform set_config('request.jwt.claim.sub', v_auth_gestionnaire::text, true);
  if (select value -> 'payee' from public.get_bons_fournisseurs_devise() as value
    where value ->> 'id' = v_bon::text) is distinct from 'null'::jsonb then
    raise exception 'Le statut de paiement doit rester réservé au propriétaire';
  end if;
  begin
    perform public.marquer_bon_fournisseur_paye(v_bon);
    raise exception 'Paiement non autorisé accepté';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_bon_fournisseur(v_bon, v_version, v_lignes);
    raise exception 'Modification non autorisée acceptée';
  exception when insufficient_privilege then null;
  end;
end
$test$;
