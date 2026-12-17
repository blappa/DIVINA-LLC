-- À exécuter après la migration dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_employe uuid;
  v_simulation uuid := gen_random_uuid();
  v_resultat jsonb;
begin
  select auth_user_id, id into v_auth, v_employe
  from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null
  limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);

  insert into public.simulations_objectif(
    id, numero, cree_par, montant_cible, debut, fin, cout_achat_total,
    revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation, -987654319, v_employe, 1000, current_date, current_date + 6,
    9999, 1000, 20, false
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu,
    devise_achat_snapshot, prix_achat_usd_snapshot
  ) values
    (v_simulation, 'TEST-COUT-A', 'A', 40, 100, 8, 1000, 10, 10, 2, 400, 1000, 'FCFA', null),
    (v_simulation, 'TEST-COUT-B', 'B', 600, 1000, 7, 1000, 10, 10, 3, 6000, 10000, 'USD', 1.25),
    (v_simulation, 'TEST-COUT-C', 'C', 200, 1000, 10, 1000, 10, 10, 0, 2000, 10000, null, null);
  if (select sum(cout_total) from public.simulations_objectif_lignes where simulation_id = v_simulation) <> 1880 then
    raise exception 'Coût des lignes incorrect';
  end if;
  select r into v_resultat
  from public.get_simulations_objectif_statuts() r
  where r->>'id' = v_simulation::text;
  if (v_resultat->>'cout_achat_total')::bigint <> 1880
    or (v_resultat->>'cout_achat_fcfa')::bigint <> 80
    or (v_resultat->>'cout_achat_usd')::numeric <> 3.75
    or (v_resultat->>'cout_achat_incomplet')::boolean then
    raise exception 'Totaux par devise ou quantités incorrects : %', v_resultat;
  end if;
  set local role authenticated;
  select r into v_resultat from public.get_simulations_objectif_statuts() r
  where r->>'id' = v_simulation::text;
  if (v_resultat->'devises_achat' @> '["USD", "FCFA"]'::jsonb) is not true then
    raise exception 'Devises des lignes absentes du résultat';
  end if;
  reset role;
  update public.simulations_objectif_lignes set a_commander = 0
  where simulation_id = v_simulation;
  set local role authenticated;
  select r into v_resultat from public.get_simulations_objectif_statuts() r
  where r->>'id' = v_simulation::text;
  if (v_resultat->'devises_achat' @> '["USD", "FCFA"]'::jsonb) is not true
    or (v_resultat->>'cout_achat_usd')::numeric <> 0
    or (v_resultat->>'cout_achat_fcfa')::numeric <> 0 then
    raise exception 'Les devises doivent rester connues quand le coût est nul';
  end if;
  reset role;
  update public.simulations_objectif_lignes set a_commander = case code
    when 'TEST-COUT-A' then 2 when 'TEST-COUT-B' then 3 else 0 end
  where simulation_id = v_simulation;
  update public.simulations_objectif_lignes
  set a_commander = 1, cout_total = 9999
  where simulation_id = v_simulation and code = 'TEST-COUT-C';
  select r into v_resultat from public.get_simulations_objectif_statuts() r
  where r->>'id' = v_simulation::text;
  if not (v_resultat->>'cout_achat_incomplet')::boolean
    or (v_resultat->>'cout_achat_total')::bigint <> 2080
    or (select cout_total from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = 'TEST-COUT-C') <> 200 then
    raise exception 'Prix manquant ou recalcul incorrect : %', v_resultat;
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.get_simulations_objectif_statuts();
    raise exception 'Consultation sans propriétaire acceptée';
  exception when insufficient_privilege then null;
  end;
end
$test$;
