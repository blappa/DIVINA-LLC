-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_code text := 'TEST-EDITION-' || gen_random_uuid()::text;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_etat jsonb;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, created_at
  ) overriding system value values (
    v_simulation, -9223372036854775701, v_owner, v_groupe, 1000, v_jour - 1,
    v_jour + 9, 400, 1000, 10, now() - interval '2 hours'
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_simulation, v_code, 'Test', 40, 100, 10, 1000, 10, 7, 0, 400, 1000);
  execute 'set local role authenticated';
  select valeur into strict v_etat from public.get_simulations_objectif_statuts() valeur
  where valeur ->> 'id' = v_simulation::text;
  if (v_etat ->> 'verrouillee')::boolean or v_etat ->> 'statut_calcul' <> 'EN_COURS' then
    raise exception 'Simulation en cours incorrectement verrouillée : %', v_etat;
  end if;
  perform public.modifier_ligne_simulation_objectif(v_simulation, v_code, 40, 200);
  execute 'reset role';
  if not exists (
    select 1 from public.simulations_objectif_lignes
    where simulation_id = v_simulation and code = v_code and prix_vente = 200 and quantite = 5
  ) or (select quantite_totale from public.simulations_objectif where id = v_simulation) <> 5 then
    raise exception 'La modification ou le recalcul de la simulation a échoué';
  end if;
end
$test$;