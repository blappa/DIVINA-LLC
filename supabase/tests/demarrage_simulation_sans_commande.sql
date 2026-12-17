-- À exécuter dans une transaction qui sera annulée, sur une base de test.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_autre_vendeur uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_future uuid := gen_random_uuid();
  v_avec_commande uuid := gen_random_uuid();
  v_vide uuid := gen_random_uuid();
  v_vente uuid := gen_random_uuid();
  v_code text := 'TEST-SANS-COMMANDE-' || gen_random_uuid()::text;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_etat jsonb;
  v_bloque boolean;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values
    (v_groupe, 'TEST-A-' || v_groupe::text),
    (v_autre_groupe, 'TEST-B-' || v_autre_groupe::text);
  insert into public.employes(id, prenom, nom, role, groupe_id) values
    (v_vendeur, 'Test', 'A', 'VENDEUR', v_groupe),
    (v_autre_vendeur, 'Test', 'B', 'VENDEUR', v_autre_groupe);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Test sans commande', 100, 40, 10);
  insert into public.simulations_objectif(
    id, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, created_at
  ) values
    (v_simulation, v_owner, v_groupe, 1000, v_jour - 1, v_jour + 9,
      0, 1000, 10, now() - interval '2 hours'),
    (v_future, v_owner, v_groupe, 1000, v_jour + 1, v_jour + 9,
      0, 1000, 10, now() - interval '2 hours'),
    (v_avec_commande, v_owner, v_groupe, 1000, v_jour - 1, v_jour + 9,
      400, 1000, 10, now() - interval '2 hours'),
    (v_vide, v_owner, v_groupe, 1000, v_jour - 1, v_jour + 9,
      0, 1000, 10, now() - interval '2 hours');
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_simulation, v_code, 'Test', 40, 100, 10, 1000, 10, 7, 0, 0, 1000),
    (v_future, v_code, 'Test', 40, 100, 10, 1000, 10, 7, 0, 0, 1000),
    (v_avec_commande, v_code, 'Test', 40, 100, 0, 1000, 10, 7, 10, 400, 1000);
  insert into public.ventes(id, vendeuse_id, produit, qte, total, created_at)
  values
    (v_vente, v_vendeur, 'Comptée', 1, 200, now() - interval '1 hour'),
    (gen_random_uuid(), v_vendeur, 'Avant création', 1, 300, now() - interval '3 hours'),
    (gen_random_uuid(), v_autre_vendeur, 'Autre groupe', 1, 400, now() - interval '1 hour');

  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if v_etat ->> 'statut_calcul' <> 'EN_COURS'
    or not (v_etat ->> 'verrouillee')::boolean
    or not (v_etat ->> 'sans_commande')::boolean
    or (v_etat ->> 'ca_realise')::numeric <> 200 then
    raise exception 'Démarrage ou calcul incorrect : %', v_etat;
  end if;
  update public.ventes set annulee_le = now() where id = v_vente;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if (v_etat ->> 'ca_realise')::numeric <> 0 then raise exception 'Annulation non déduite'; end if;

  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_future::text;
  if v_etat ->> 'statut_calcul' <> 'A_VENIR'
    or (v_etat ->> 'verrouillee')::boolean
    or (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Simulation future incorrecte : %', v_etat;
  end if;
  update public.simulations_objectif set montant_cible = 1500 where id = v_future;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_avec_commande::text;
  if v_etat ->> 'statut_calcul' <> 'EN_RETARD'
    or (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Suivi activé sans paiement : %', v_etat;
  end if;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_vide::text;
  if (v_etat ->> 'sans_commande')::boolean then
    raise exception 'Une simulation vide est considérée comme démarrée';
  end if;

  v_bloque := false;
  begin
    update public.simulations_objectif set montant_cible = 2000 where id = v_simulation;
  exception when object_not_in_prerequisite_state then v_bloque := true; end;
  if not v_bloque then raise exception 'Modification après démarrage acceptée'; end if;
  v_bloque := false;
  begin
    delete from public.simulations_objectif where id = v_simulation;
  exception when object_not_in_prerequisite_state then v_bloque := true; end;
  if not v_bloque then raise exception 'Suppression après démarrage acceptée'; end if;
  v_bloque := false;
  begin
    perform public.remplacer_lignes_simulation_objectif(v_simulation, '[]'::jsonb);
  exception when object_not_in_prerequisite_state then v_bloque := true; end;
  if not v_bloque then raise exception 'Remplacement après démarrage accepté'; end if;
  v_bloque := false;
  begin
    perform public.creer_bon_fournisseur_simulation(null, v_jour, '[]'::jsonb, null, v_future);
  exception when invalid_parameter_value then v_bloque := true; end;
  if not v_bloque then raise exception 'Bon sans article à commander accepté'; end if;

  update public.simulations_objectif set fin = fin + 1 where id = v_simulation;
  update public.simulations_objectif_lignes set par_semaine = 6 where simulation_id = v_simulation;
  perform public.remplacer_lignes_simulation_objectif(
    v_avec_commande, jsonb_build_array(jsonb_build_object(
      'code', v_code, 'produit', 'Test', 'prix_achat', 40, 'prix_vente', 100,
      'stock', 10, 'part_cible', 1000, 'a_commander', 0
    ))
  );
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_avec_commande::text;
  if not (v_etat ->> 'sans_commande')::boolean or not (v_etat ->> 'verrouillee')::boolean then
    raise exception 'Conversion en simulation sans commande incorrecte : %', v_etat;
  end if;
end
$test$;
