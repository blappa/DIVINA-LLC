-- À exécuter dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_employe uuid;
  v_fournisseur uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_objectif uuid;
  v_debut date := (now() at time zone 'Africa/Douala')::date + 1;
  v_bon jsonb;
begin
  select auth_user_id, id into v_auth, v_employe from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  v_objectif := (public.creer_objectif_ca(9900, v_debut, v_debut + 10, 'QUOTIDIENNE', true) ->> 'id')::uuid;
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test petite quantité', 'ETRANGER');
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values ('TEST-PETITE-QUANTITE', 'Test', 100, 40, 1, 0, v_fournisseur);
  insert into public.simulations_objectif(
    id, cree_par, objectif_id, montant_cible, debut, fin, cout_achat_total,
    revenu_prevu_total, quantite_totale
  ) values (v_simulation, v_employe, v_objectif, 9900, v_debut, v_debut + 10, 3960, 9900, 99);
  perform set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif set fin_initiale = v_debut + 6 where id = v_simulation;
  perform set_config('app_private.synchro_bon_simulation', '', true);
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_simulation, 'TEST-PETITE-QUANTITE', 'Test', 40, 100, 0, 9900, 99, 63, 99, 3960, 9900);
  begin
    perform public.creer_bon_simulation_petite_quantite(
      v_fournisseur, v_debut,
      '[{"code":"TEST-PETITE-QUANTITE","quantite":100,"prix_usd":1}]',
      null, v_simulation, v_debut + 4
    );
    raise exception 'Le seuil de 100 a été accepté';
  exception when invalid_parameter_value then null;
  end;
  if exists (select 1 from public.commandes_fournisseurs where simulation_id = v_simulation) then
    raise exception 'Un bon a été créé malgré le seuil';
  end if;
  v_bon := public.creer_bon_simulation_petite_quantite(
    v_fournisseur, v_debut,
    '[{"code":"TEST-PETITE-QUANTITE","quantite":99,"prix_usd":1}]',
    null, v_simulation, v_debut + 4
  );
  if v_bon ->> 'id' is null or not exists (
    select 1 from public.simulations_objectif
    where id = v_simulation and bon_commande_cree
      and debut = v_debut + 4 and fin = v_debut + 14 and fin_initiale = v_debut + 10
  ) then raise exception 'Le bon, la date ou le verrouillage est incorrect'; end if;
  if not (select (value ->> 'verrouillee')::boolean
    from public.get_simulations_objectif_statuts() as value
    where value ->> 'id' = v_simulation::text) then
    raise exception 'La petite commande doit verrouiller la simulation avant paiement';
  end if;
  if not exists (
    select 1 from public.simulations_objectif_lignes
    where simulation_id = v_simulation and par_semaine = 63
  ) then raise exception 'Rythme hebdomadaire incorrect'; end if;
  if not exists (
    select 1 from public.objectifs_ca
    where id = v_objectif and debut = v_debut + 4 and fin = v_debut + 14
  ) then raise exception 'Les dates de suivi de l’objectif sont incorrectes'; end if;
end
$test$;
