-- Uniquement sur une base de test isolée.
begin;

create function pg_temp.refuser_compensation_validation()
returns trigger language plpgsql as $function$
begin
  raise exception 'Échec de compensation simulé';
end
$function$;

do $test$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_autre_user uuid := gen_random_uuid();
  v_owner uuid;
  v_manager uuid;
  v_depense uuid;
  v_echec uuid;
  v_solde bigint;
  v_ca bigint;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user), (v_autre_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Propriétaire', 'PROPRIETAIRE', v_owner_user)
    returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user)
    returning id into v_manager;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Autre gestionnaire', 'GESTIONNAIRE', v_autre_user);
  insert into public.depenses(libelle, montant, cree_par, statut_validation, mode_retrait)
    values ('Dépense à récompenser', 1500, v_manager, 'EN_ATTENTE_PROPRIETAIRE', 'MOMO')
    returning id into v_depense;
  insert into public.depenses(libelle, montant, cree_par, statut_validation, mode_retrait)
    values ('Échec de compensation', 200, v_manager, 'EN_ATTENTE_PROPRIETAIRE', 'MOMO')
    returning id into v_echec;

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    perform public.valider_depense_avec_recompense(v_depense);
    raise exception 'Validation accordée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  select solde into strict v_solde from public.tresorerie_comptes where type = 'MOMO';
  select coalesce(sum(total), 0) into v_ca from public.obtenir_mouvements_ca();
  perform public.valider_depense_avec_recompense(v_depense);
  if (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_solde
    or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca
    or not exists (select 1 from public.depenses where id = v_depense
      and recompensee and statut_validation = 'VALIDEE' and validee_par_proprietaire = v_owner)
    or (select count(*) from public.tresorerie_mouvements where depense_reference = v_depense) <> 2
    or not exists (select 1 from public.obtenir_depenses_recompensees()
      where depense_id = v_depense and montant_recompense = 1500) then
    raise exception 'Validation récompensée incorrecte';
  end if;
  begin
    perform public.valider_depense_avec_recompense(v_depense);
    raise exception 'Double validation autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  if (select count(*) from public.obtenir_recompenses_depenses_personnelles()) <> 1
    or not exists (select 1 from public.obtenir_recompenses_depenses_personnelles()
      where depense_id = v_depense and montant_recompense = 1500) then
    raise exception 'Compensation personnelle inaccessible ou incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', v_autre_user::text, true);
  if exists (select 1 from public.obtenir_recompenses_depenses_personnelles()) then
    raise exception 'Compensation visible par un autre employé';
  end if;
  perform set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  begin
    perform public.obtenir_recompenses_depenses_personnelles();
    raise exception 'RPC personnelle accessible sans profil employé';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  begin
    perform public.obtenir_recompenses_depenses_personnelles();
    raise exception 'RPC personnelle accessible au propriétaire';
  exception when insufficient_privilege then null;
  end;

  create trigger refuser_compensation_validation
    before insert on public.tresorerie_mouvements
    for each row when (new.recompense_depense)
    execute function pg_temp.refuser_compensation_validation();
  begin
    perform public.valider_depense_avec_recompense(v_echec);
    raise exception 'Échec de compensation non détecté';
  exception when raise_exception then
    if sqlerrm <> 'Échec de compensation simulé' then raise; end if;
  end;
  if not exists (select 1 from public.depenses where id = v_echec
      and not recompensee and statut_validation = 'EN_ATTENTE_PROPRIETAIRE')
    or exists (select 1 from public.tresorerie_mouvements where depense_reference = v_echec)
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_solde then
    raise exception 'Validation non atomique';
  end if;
end
$test$;

rollback;
