-- Run only inside a transaction that will be rolled back.
insert into auth.users (id) values ('b6a1c0de-0000-4000-8000-000000000001');
insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('b6a1c0de-0000-4000-8000-000000000011', 'Test', 'Proprietaire', 'PROPRIETAIRE', 'b6a1c0de-0000-4000-8000-000000000001');
insert into public.fournisseurs (id, nom) values ('b6a1c0de-0000-4000-8000-000000000021', 'Test sans localisation');
insert into public.simulations_objectif
  (id, cree_par, montant_cible, debut, fin, cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree)
values ('b6a1c0de-0000-4000-8000-000000000031', 'b6a1c0de-0000-4000-8000-000000000011',
  1000, current_date, current_date + 6, 100, 200, 7, true);
insert into public.simulations_objectif_lignes
  (simulation_id, code, produit, stock, prix_achat, prix_vente, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu)
values ('b6a1c0de-0000-4000-8000-000000000031', 'TEST-BON-REPORT', 'Test', 0, 10, 20, 100, 7, 7, 7, 70, 140);
insert into public.commandes_fournisseurs (id, reference, fournisseur_id, date_prevue, simulation_id) values
  ('b6a1c0de-0000-4000-8000-000000000041', 'TEST-BON-REPORT-1', 'b6a1c0de-0000-4000-8000-000000000021', current_date - 2,
   'b6a1c0de-0000-4000-8000-000000000031'),
  ('b6a1c0de-0000-4000-8000-000000000042', 'TEST-BON-REPORT-2', 'b6a1c0de-0000-4000-8000-000000000021', current_date - 2, null);

do $test$
declare
  v_aujourdhui date := (now() at time zone 'Africa/Douala')::date;
  v_statut text;
begin
  perform set_config('request.jwt.claim.sub', 'b6a1c0de-0000-4000-8000-000000000001', true);
  perform public.repousser_bon_fournisseur('b6a1c0de-0000-4000-8000-000000000041', v_aujourdhui + 10);
  if not exists (
    select 1 from public.simulations_objectif
    where id = 'b6a1c0de-0000-4000-8000-000000000031'
      and debut = v_aujourdhui + 10 and fin = v_aujourdhui + 16 and fin_initiale = fin
  ) then raise exception 'La simulation n’a pas suivi la nouvelle date'; end if;
  begin
    perform public.repousser_bon_fournisseur('b6a1c0de-0000-4000-8000-000000000041', v_aujourdhui + 5);
    raise exception 'Une date antérieure a été acceptée';
  exception when invalid_parameter_value then null;
  end;
  perform public.annuler_bon_fournisseur('b6a1c0de-0000-4000-8000-000000000041');
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value
  where value ->> 'id' = 'b6a1c0de-0000-4000-8000-000000000031';
  if v_statut <> 'ANNULEE' then raise exception 'Statut de simulation incorrect : %', v_statut; end if;
  begin
    perform public.annuler_bon_fournisseur('b6a1c0de-0000-4000-8000-000000000041');
    raise exception 'Un bon déjà annulé a été annulé de nouveau';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.resimuler_simulation_annulee('b6a1c0de-0000-4000-8000-000000000031');
  perform public.annuler_bon_fournisseur('b6a1c0de-0000-4000-8000-000000000042');
  perform public.supprimer_simulation_objectif('b6a1c0de-0000-4000-8000-000000000031');
  if not exists (select 1 from public.commandes_fournisseurs
    where id = 'b6a1c0de-0000-4000-8000-000000000041' and simulation_id is null) then
    raise exception 'Le bon doit survivre à la suppression de la simulation';
  end if;
end
$test$;

