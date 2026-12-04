set local role authenticated;
do $test$
declare
  v_aujourdhui date := (now() at time zone 'Africa/Douala')::date;
  v_statut text;
  v_objectif uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000301';
  if v_statut <> 'REUSSIE_EN_RETARD' then raise exception 'Statut tardif incorrect : %', v_statut; end if;
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000302';
  if v_statut <> 'ECHOUEE' then raise exception 'Statut échoué incorrect : %', v_statut; end if;
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000303';
  if v_statut <> 'REUSSIE' then raise exception 'Statut réussi incorrect : %', v_statut; end if;
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000304';
  if v_statut <> 'A_VENIR' then raise exception 'Statut à venir incorrect : %', v_statut; end if;
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000305';
  if v_statut <> 'EN_COURS' then raise exception 'Statut en cours incorrect : %', v_statut; end if;

  perform public.prolonger_simulation_objectif('00000000-0000-4000-8000-000000000301', v_aujourdhui + 5);
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000301';
  if v_statut <> 'REUSSIE_EN_RETARD' then raise exception 'La relance a effacé le retard'; end if;
  perform public.prolonger_simulation_objectif('00000000-0000-4000-8000-000000000302', v_aujourdhui + 5);
  select value ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as value where value ->> 'id' = '00000000-0000-4000-8000-000000000302';
  if v_statut <> 'EN_COURS' then raise exception 'La relance ne reprend pas les ventes'; end if;
  if not exists (
    select 1 from public.simulations_objectif
    where id = '00000000-0000-4000-8000-000000000302'
      and fin_initiale = v_aujourdhui - 5 and fin = v_aujourdhui + 5
  ) then raise exception 'Les échéances ont été perdues'; end if;
  if (select par_semaine from public.simulations_objectif_lignes
    where simulation_id = '00000000-0000-4000-8000-000000000302') <> 7 then
    raise exception 'Rythme hebdomadaire non recalculé';
  end if;
  perform public.creer_objectif_ca(100, v_aujourdhui, v_aujourdhui + 10, 'QUOTIDIENNE', true);
  perform public.creer_objectif_ca(200, v_aujourdhui, v_aujourdhui + 10, 'QUOTIDIENNE', true);
  if (select count(*) from public.objectifs_ca where statut = 'ACTIF') < 4 then
    raise exception 'Les objectifs actifs ont été remplacés';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  begin
    perform public.get_simulations_objectif_statuts();
    raise exception 'Simulations visibles par un gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;
do $test$
begin
  begin
    update public.simulations_objectif set montant_cible = 1
    where id = '00000000-0000-4000-8000-000000000302';
    raise exception 'Modification du montant verrouillé acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    update public.simulations_objectif_lignes set quantite = 1
    where simulation_id = '00000000-0000-4000-8000-000000000302';
    raise exception 'Modification de la ligne verrouillée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$test$;
