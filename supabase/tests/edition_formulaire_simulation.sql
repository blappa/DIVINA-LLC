-- À exécuter dans une transaction annulée ; ne consomme aucune séquence.
do $test$
declare
  v_auth uuid;
  v_employe uuid;
  v_fournisseur_a uuid := gen_random_uuid();
  v_fournisseur_b uuid := gen_random_uuid();
  v_objectif uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_simulation_sans_bon uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_version text;
  v_bon_version timestamptz;
  v_taux numeric;
  v_prix_b integer;
  v_lignes_a jsonb := '[{"code":"TEST-FORM-A","part_cible":1200,"stock":2,"prix_achat":40,"prix_vente":100,"prix_achat_usd_snapshot":null,"a_commander":10}]';
  v_lignes_b jsonb;
  v_criteres_a jsonb;
  v_criteres_b jsonb;
begin
  if has_function_privilege('anon', 'public.get_simulation_edition(uuid)', 'execute')
    or has_function_privilege('anon', 'public.modifier_formulaire_simulation(uuid,text,uuid,timestamptz,integer,date,date,text,boolean,jsonb,jsonb)', 'execute') then
    raise exception 'Permissions de fonctions trop larges';
  end if;
  select auth_user_id, id into v_auth, v_employe from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  select taux into v_taux from app_private.taux_change_usd where id;
  v_prix_b := round(coalesce(v_taux, 600) * 0.1)::integer;
  insert into public.fournisseurs(id, nom, localisation) values
    (v_fournisseur_a, 'Test formulaire A', 'CAMEROUN'),
    (v_fournisseur_b, 'Test formulaire B', 'ETRANGER');
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values ('TEST-FORM-A', 'A', 100, 40, null, 2, v_fournisseur_a),
    ('TEST-FORM-B', 'B', 200, v_prix_b, 0.1, 3, v_fournisseur_b);
  insert into public.objectifs_ca(id, cree_par, montant_cible, debut, fin, frequence_notification, suivre)
  values (v_objectif, v_employe, 1000, current_date, current_date + 6, 'QUOTIDIENNE', true);
  insert into public.simulations_objectif(
    id, numero, cree_par, objectif_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation, -987654321, v_employe, v_objectif, 1000, current_date,
    current_date + 6, 400, 1000, 10, true
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu, fournisseur_id_snapshot
  ) values (v_simulation, 'TEST-FORM-A', 'A', 40, 100, 2, 1000, 10, 10, 8, 400, 1000, v_fournisseur_a);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, simulation_id, devise, total, total_devise
  ) values (v_bon, 'TEST-FORM-' || v_bon::text, v_fournisseur_a, v_employe, v_simulation, 'FCFA', 320, 320);
  insert into public.commandes_fournisseurs_lignes(
    commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) select v_bon, id, code, nom, 8, 40, 40 from public.articles where code = 'TEST-FORM-A';
  v_criteres_a := jsonb_build_object('fournisseur_id', v_fournisseur_a, 'devise', 'FCFA',
    'prix_min', '20', 'prix_max', '50', 'nombre', 1);
  v_criteres_b := jsonb_build_object('fournisseur_id', v_fournisseur_b, 'devise', 'USD',
    'prix_min', '0.05', 'prix_max', '0.5', 'nombre', 1);
  v_lignes_b := jsonb_build_array(jsonb_build_object(
    'code', 'TEST-FORM-B', 'part_cible', 2000, 'stock', 3, 'prix_achat', v_prix_b,
    'prix_vente', 200, 'prix_achat_usd_snapshot', 0.1, 'a_commander', 7));

  select public.get_simulation_edition(v_simulation) ->> 'version' into v_version;
  select updated_at into v_bon_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_formulaire_simulation(
    v_simulation, v_version, v_bon, v_bon_version, 1200, current_date + 1,
    current_date + 7, 'HEBDOMADAIRE', false, v_criteres_a, v_lignes_a);
  if not exists (select 1 from public.simulations_objectif
      where id = v_simulation and montant_cible = 1200 and debut = current_date + 1
        and fin = current_date + 7 and fin_initiale = current_date + 7
        and criteres_selection ->> 'prix_min' = '20')
    or not exists (select 1 from public.objectifs_ca where id = v_objectif
      and montant_cible = 1200 and frequence_notification = 'HEBDOMADAIRE' and suivre = false)
    or not exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-FORM-A' and qte_commandee = 10) then
    raise exception 'Recalcul du formulaire et synchronisation incorrects';
  end if;
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation, '0', v_bon, v_bon_version, 1200, current_date + 1,
      current_date + 7, 'HEBDOMADAIRE', false, v_criteres_a, v_lignes_a);
    raise exception 'Version périmée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  select public.get_simulation_edition(v_simulation) ->> 'version' into v_version;
  select updated_at into v_bon_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_formulaire_simulation(
    v_simulation, v_version, v_bon, v_bon_version, 2000, current_date + 1,
    current_date + 7, 'QUOTIDIENNE', true, v_criteres_b, v_lignes_b);
  if not exists (select 1 from public.commandes_fournisseurs
      where id = v_bon and fournisseur_id = v_fournisseur_b and devise = 'USD'
        and total_devise = 0.7)
    or not exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-FORM-B' and qte_commandee = 7)
    or exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-FORM-A')
    or not exists (select 1 from public.simulations_objectif
      where id = v_simulation and montant_cible = 2000 and revenu_prevu_total = 2000) then
    raise exception 'Changement de fournisseur ou devise incorrect';
  end if;
  update public.commandes_fournisseurs_lignes set qte_recue = 1
  where commande_id = v_bon and code = 'TEST-FORM-B';
  select public.get_simulation_edition(v_simulation) ->> 'version' into v_version;
  select updated_at into v_bon_version from public.commandes_fournisseurs where id = v_bon;
  perform public.modifier_formulaire_simulation(
    v_simulation, v_version, v_bon, v_bon_version, 3200, current_date + 1,
    current_date + 7, 'QUOTIDIENNE', true,
    '{"fournisseur_id":null,"prix_min":null,"prix_max":null,"nombre":2}'::jsonb,
    v_lignes_a || v_lignes_b);
  if not exists (select 1 from public.commandes_fournisseurs
      where id = v_bon and fournisseur_id = v_fournisseur_b)
    or (select count(*) from public.commandes_fournisseurs_lignes where commande_id = v_bon) <> 1
    or not exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-FORM-B' and qte_recue = 1)
    or (select count(*) from public.simulations_objectif_lignes where simulation_id = v_simulation) <> 2 then
    raise exception 'Tous les fournisseurs ou réception partielle incorrects';
  end if;
  select public.get_simulation_edition(v_simulation) ->> 'version' into v_version;
  select updated_at into v_bon_version from public.commandes_fournisseurs where id = v_bon;
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation, v_version, v_bon, v_bon_version, 1200, current_date + 1,
      current_date + 7, 'QUOTIDIENNE', true, v_criteres_a, v_lignes_a);
    raise exception 'Changement de fournisseur accepté après réception';
  exception when invalid_parameter_value then null;
  end;
  if not exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = v_bon and code = 'TEST-FORM-B' and qte_recue = 1)
    or (select montant_cible from public.simulations_objectif where id = v_simulation) <> 3200 then
    raise exception 'Refus non atomique';
  end if;
  update public.commandes_fournisseurs set payee = true where id = v_bon;
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation, v_version, v_bon, v_bon_version, 2000, current_date + 1,
      current_date + 7, 'QUOTIDIENNE', true, v_criteres_b, v_lignes_b);
    raise exception 'Simulation payée modifiée';
  exception when object_not_in_prerequisite_state then null;
  end;
  insert into public.simulations_objectif(
    id, numero, cree_par, montant_cible, debut, fin, cout_achat_total,
    revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation_sans_bon, -987654320, v_employe, 1000, current_date,
    current_date + 6, 400, 1000, 10, false
  );
  select public.get_simulation_edition(v_simulation_sans_bon) ->> 'version' into v_version;
  perform public.modifier_formulaire_simulation(
    v_simulation_sans_bon, v_version, null, null, 1200, current_date,
    current_date + 6, 'QUOTIDIENNE', false, v_criteres_a, v_lignes_a);
  if not exists (select 1 from public.simulations_objectif s
      join public.objectifs_ca o on o.id = s.objectif_id
      where s.id = v_simulation_sans_bon and s.montant_cible = 1200
        and o.montant_cible = 1200 and o.suivre = false) then
    raise exception 'Édition sans bon ou création de l’objectif incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.get_simulation_edition(v_simulation_sans_bon);
    raise exception 'Consultation sans propriétaire acceptée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation_sans_bon, v_version, null, null, 1200, current_date,
      current_date + 6, 'QUOTIDIENNE', false, v_criteres_a, v_lignes_a);
    raise exception 'Modification sans propriétaire acceptée';
  exception when insufficient_privilege then null;
  end;
end
$test$;
