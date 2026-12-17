-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_vendeur_a uuid := gen_random_uuid();
  v_vendeur_b uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_future uuid := gen_random_uuid();
  v_petite uuid := gen_random_uuid();
  v_objectif uuid;
  v_vente uuid := gen_random_uuid();
  v_code text := 'TEST-CYCLE-' || gen_random_uuid()::text;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_bon jsonb;
  v_futur_bon jsonb;
  v_petit_bon jsonb;
  v_manuel jsonb;
  v_autre_auth uuid;
  v_etat jsonb;
  v_bloque boolean := false;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values
    (v_groupe_a, 'TEST-A-' || v_groupe_a::text),
    (v_groupe_b, 'TEST-B-' || v_groupe_b::text);
  insert into public.employes(id, prenom, nom, role, groupe_id) values
    (v_vendeur_a, 'Test', 'A', 'VENDEUR', v_groupe_a),
    (v_vendeur_b, 'Test', 'B', 'VENDEUR', v_groupe_b);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test cycle simulation', 'CAMEROUN');
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_code, 'Test cycle simulation', 100, 40, 0, v_fournisseur);
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, v_jour,
      jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1, 'prix_devise', 40)),
      null, null
    );
    raise exception 'Création manuelle sans groupe acceptée';
  exception when not_null_violation then null;
  end;
  v_manuel := public.creer_bon_fournisseur_devise(
    v_fournisseur, v_jour,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1, 'prix_devise', 40)),
    null, v_groupe_a
  );
  if not exists (
    select 1 from public.commandes_fournisseurs
    where id = (v_manuel ->> 'id')::uuid and groupe_id = v_groupe_a
  ) then raise exception 'Groupe non transmis au bon manuel'; end if;
  select auth_user_id into v_autre_auth from public.employes
  where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  if v_autre_auth is null then raise exception 'Gestionnaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_autre_auth::text, true);
  if exists (select 1 from public.obtenir_groupes_entites('commandes_fournisseurs')) then
    raise exception 'La RPC a exposé un groupe au gestionnaire';
  end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  v_objectif := (public.creer_objectif_ca(1000, v_jour - 1, v_jour + 9, 'QUOTIDIENNE', true) ->> 'id')::uuid;
  insert into public.simulations_objectif(
    id, numero, cree_par, objectif_id, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) overriding system value values
    (v_simulation, -9223372036854775807, v_owner, v_objectif, v_groupe_a,
      1000, v_jour - 1, v_jour + 9, 4000, 10000, 100),
    (v_future, -9223372036854775806, v_owner, null, v_groupe_b,
      1000, v_jour + 2, v_jour + 12, 4000, 10000, 100),
    (v_petite, -9223372036854775805, v_owner, null, v_groupe_a,
      1000, v_jour - 1, v_jour + 9, 1000, 2500, 25);
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_simulation, v_code, 'Test', 40, 100, 0, 1000, 100, 64, 100, 4000, 10000),
    (v_future, v_code, 'Test', 40, 100, 0, 1000, 100, 64, 100, 4000, 10000),
    (v_petite, v_code, 'Test', 40, 100, 0, 1000, 25, 16, 25, 1000, 2500);

  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if v_etat ->> 'statut_calcul' <> 'EN_RETARD' or (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Simulation sans bon déjà active : %', v_etat;
  end if;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_future::text;
  if v_etat ->> 'statut_calcul' <> 'A_VENIR' then raise exception 'Date future incorrecte'; end if;

  v_bon := public.creer_bon_fournisseur_simulation(
    v_fournisseur, v_jour,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 100, 'prix_devise', 40)),
    null, v_simulation
  );
  if not exists (
    select 1 from public.commandes_fournisseurs c
    join public.commandes_fournisseurs_lignes l on l.commande_id = c.id
    where c.id = (v_bon ->> 'id')::uuid and c.simulation_id = v_simulation
      and c.groupe_id = v_groupe_a and c.fournisseur_id = v_fournisseur
      and not c.payee and l.code = v_code and l.qte_commandee = 100
  ) then raise exception 'Informations du bon perdues'; end if;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if v_etat ->> 'statut_calcul' <> 'EN_RETARD' or (v_etat ->> 'verrouillee')::boolean
    or (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Le bon non payé a verrouillé ou activé la simulation : %', v_etat;
  end if;
  begin
    perform public.creer_bon_fournisseur_simulation(
      v_fournisseur, v_jour,
      jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 100, 'prix_devise', 40)),
      null, v_simulation
    );
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Deuxième bon accepté'; end if;
  v_bloque := false;
  begin
    perform public.modifier_formulaire_simulation(
      v_simulation, '', (v_bon ->> 'id')::uuid, now(), 2000, v_jour, v_jour + 9,
      'QUOTIDIENNE', true, '{}'::jsonb, '[]'::jsonb
    );
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Modification de la simulation verrouillée acceptée'; end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs set groupe_id = v_groupe_b
    where id = (v_bon ->> 'id')::uuid;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Modification du groupe hérité acceptée'; end if;

  v_petit_bon := public.creer_bon_simulation_petite_quantite(
    v_fournisseur, v_jour,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 25, 'prix_devise', 40)),
    null, v_petite, v_jour
  );
  if v_petit_bon ->> 'id' is null or not exists (
    select 1 from public.simulations_objectif
    where id = v_petite and montant_cible = 1000 and revenu_prevu_total = 2500
      and debut = v_jour and bon_commande_cree
  ) or exists (
    select 1 from public.commandes_fournisseurs
    where id = (v_petit_bon ->> 'id')::uuid and verrouillage_anticipe
  ) then raise exception 'La petite commande a modifié la simulation'; end if;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_petite::text;
  if (v_etat ->> 'verrouillee')::boolean then
    raise exception 'La petite commande non payée a verrouillé la simulation : %', v_etat;
  end if;
  if not exists (
    select 1 from public.simulations_objectif s join public.objectifs_ca o on o.id = s.objectif_id
    where s.id = v_simulation and s.montant_cible = 1000
      and s.revenu_prevu_total = 10000 and o.montant_cible = 1000
  ) then raise exception 'La création du bon a changé la cible ou le revenu'; end if;

  insert into public.ventes(id, vendeuse_id, produit, qte, total, created_at)
  values (v_vente, v_vendeur_a, 'Test', 1, 200, now() - interval '30 minutes');
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if (v_etat ->> 'ca_realise')::numeric <> 0 then raise exception 'Vente comptée avant paiement'; end if;
  perform public.marquer_bon_fournisseur_paye((v_bon ->> 'id')::uuid);
  -- Simule un paiement une heure auparavant afin de tester les ventes dans
  -- une même transaction, dont now() reste constant.
  update public.commandes_fournisseurs set suivi_simulation_autorise_le = now() - interval '1 hour'
  where id = (v_bon ->> 'id')::uuid;
  insert into public.ventes(vendeuse_id, produit, qte, total, created_at)
  values (v_vendeur_b, 'Test autre groupe', 1, 500, now() - interval '20 minutes'),
         (v_vendeur_a, 'Test avant paiement', 1, 700, now() - interval '2 hours');
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if v_etat ->> 'statut_calcul' <> 'EN_COURS' or (v_etat ->> 'ca_realise')::numeric <> 200 then
    raise exception 'Activation ou isolation des ventes incorrecte : %', v_etat;
  end if;
  update public.ventes set annulee_le = now() where id = v_vente;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_simulation::text;
  if (v_etat ->> 'ca_realise')::numeric <> 0 then raise exception 'Retour non déduit'; end if;

  v_futur_bon := public.creer_bon_fournisseur_simulation(
    v_fournisseur, v_jour + 2,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 100, 'prix_devise', 40)),
    null, v_future
  );
  if not exists (
    select 1 from public.commandes_fournisseurs
    where id = (v_futur_bon ->> 'id')::uuid and groupe_id = v_groupe_b
  ) then raise exception 'Groupe B non transmis'; end if;
  perform public.marquer_bon_fournisseur_paye((v_futur_bon ->> 'id')::uuid);
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_future::text;
  if v_etat ->> 'statut_calcul' <> 'A_VENIR' or (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Paiement anticipé activé trop tôt';
  end if;
  perform set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif set debut = v_jour, fin = v_jour + 10 where id = v_future;
  perform set_config('app_private.synchro_bon_simulation', '', true);
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_future::text;
  if v_etat ->> 'statut_calcul' <> 'EN_COURS' then raise exception 'Démarrage à la date non activé : %', v_etat; end if;
end
$test$;
