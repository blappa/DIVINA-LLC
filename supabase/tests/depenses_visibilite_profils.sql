-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_autre_manager uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_autre_vendeur uuid := gen_random_uuid();
  v_user uuid;
  v_id uuid;
begin
  foreach v_user in array array[v_owner, v_manager, v_autre_manager, v_vendeur, v_autre_vendeur]
  loop
    insert into auth.users(id) values (v_user);
  end loop;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner) returning id into v_id;
  perform set_config('test.dep_owner', v_id::text, true);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager) returning id into v_id;
  perform set_config('test.dep_manager', v_id::text, true);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Autre gestionnaire', 'GESTIONNAIRE', v_autre_manager) returning id into v_id;
  perform set_config('test.dep_autre_manager', v_id::text, true);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Vendeur', 'VENDEUR', v_vendeur) returning id into v_id;
  perform set_config('test.dep_vendeur', v_id::text, true);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Autre vendeur', 'VENDEUR', v_autre_vendeur) returning id into v_id;
  perform set_config('test.dep_autre_vendeur', v_id::text, true);
  perform set_config('test.dep_owner_user', v_owner::text, true);
  perform set_config('test.dep_manager_user', v_manager::text, true);
  perform set_config('test.dep_vendeur_user', v_vendeur::text, true);
  perform set_config('test.dep_autre_vendeur_user', v_autre_vendeur::text, true);
  insert into public.depenses(libelle, montant, cree_par, statut_validation, mode_retrait)
  values ('test-manager', 100, current_setting('test.dep_manager')::uuid, 'EN_ATTENTE_PROPRIETAIRE', 'ESPECE'),
         ('test-autre-manager', 200, current_setting('test.dep_autre_manager')::uuid, 'EN_ATTENTE_PROPRIETAIRE', 'ESPECE'),
         ('test-vendeur', 300, current_setting('test.dep_vendeur')::uuid, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE'),
         ('test-vendeur-refus', 300, current_setting('test.dep_vendeur')::uuid, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE'),
         ('test-autre-vendeur', 400, current_setting('test.dep_autre_vendeur')::uuid, 'EN_ATTENTE_PROPRIETAIRE', 'ESPECE');
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_id uuid;
  v_refus uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.dep_manager_user'), true);
  if (select count(*) from public.depenses where libelle like 'test-%') <> 3
    or not exists (select 1 from public.depenses where libelle = 'test-manager')
    or not exists (select 1 from public.depenses where libelle = 'test-vendeur') then
    raise exception 'Visibilité gestionnaire incorrecte';
  end if;
  select id into strict v_id from public.depenses where libelle = 'test-vendeur';
  select id into strict v_refus from public.depenses where libelle = 'test-vendeur-refus';
  begin
    perform public.traiter_depense_gestionnaire(v_refus, false, '   ');
    raise exception 'Refus sans motif autorisé';
  exception when invalid_parameter_value then null;
  end;
  perform public.traiter_depense_gestionnaire(v_refus, false, 'Indisponible');
  begin
    update public.depenses
    set cree_par = current_setting('test.dep_manager')::uuid
    where id = v_id;
    if found then raise exception 'Modification directe de l’auteur autorisée'; end if;
  exception when insufficient_privilege then null;
  end;
  perform public.traiter_depense_gestionnaire(v_id, true, null);
  if exists (select 1 from public.depenses where id = v_id) then
    raise exception 'Dépense traitée encore visible au gestionnaire';
  end if;
  begin
    perform public.traiter_depense_gestionnaire(v_id, true, null);
    raise exception 'Double validation autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.dep_vendeur_user'), true);
  if (select count(*) from public.depenses where libelle like 'test-%') <> 2
    or not exists (select 1 from public.depenses where id = v_id and statut_validation = 'EN_ATTENTE_PROPRIETAIRE')
    or not exists (select 1 from public.depenses where id = v_refus and statut_validation = 'REFUSEE' and motif_refus = 'Indisponible') then
    raise exception 'Visibilité ou validation vendeur incorrecte';
  end if;
  begin
    perform public.traiter_depense_gestionnaire(v_id, true, null);
    raise exception 'Validation autorisée au vendeur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.dep_autre_vendeur_user'), true);
  if (select count(*) from public.depenses where libelle like 'test-%') <> 1
    or not exists (select 1 from public.depenses where libelle = 'test-autre-vendeur') then
    raise exception 'Isolation des vendeurs incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.dep_owner_user'), true);
  if (select count(*) from public.depenses where libelle like 'test-%') <> 5 then
    raise exception 'Visibilité propriétaire incorrecte';
  end if;
end
$test$;
reset role;
