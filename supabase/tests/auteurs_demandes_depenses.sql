begin;

do $prepare$
declare
  v_manager uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_autre uuid := gen_random_uuid();
  v_vendeur_ancien uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_manager_id uuid;
  v_vendeur_id uuid;
  v_autre_id uuid;
  v_ancien_id uuid;
begin
  insert into auth.users(id)
    values (v_manager), (v_vendeur), (v_autre), (v_vendeur_ancien);
  insert into public.groupes(id, label) values
    (v_groupe, 'Test ' || v_groupe::text),
    (v_autre_groupe, 'Test ' || v_autre_groupe::text);
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id)
    values ('Test', 'Manager', 'GESTIONNAIRE', v_manager, v_groupe)
    returning id into v_manager_id;
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id)
    values ('Test', 'Vendeur', 'VENDEUR', v_vendeur, v_groupe)
    returning id into v_vendeur_id;
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id)
    values ('Test', 'Autre', 'VENDEUR', v_autre, v_autre_groupe)
    returning id into v_autre_id;
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id)
    values ('Test', 'Ancien', 'VENDEUR', v_vendeur_ancien, v_groupe)
    returning id into v_ancien_id;
  insert into public.depenses(libelle, montant, cree_par, statut_validation, mode_retrait)
    values
      ('Test demande visible', 10, v_vendeur_id, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE'),
      ('Test seconde demande', 10, v_vendeur_id, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE'),
      ('Test autre groupe', 10, v_autre_id, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE'),
      ('Test demande traitee', 10, v_ancien_id, 'EN_ATTENTE_PROPRIETAIRE', 'ESPECE'),
      ('Test demande propre', 10, v_manager_id, 'EN_ATTENTE_GESTIONNAIRE', 'ESPECE');
  perform set_config('test.manager_user', v_manager::text, true);
  perform set_config('test.vendeur_user', v_vendeur::text, true);
  perform set_config('test.vendeur_id', v_vendeur_id::text, true);
end
$prepare$;

set local role authenticated;
do $test$
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if (select count(*) from public.obtenir_auteurs_demandes_depenses()) <> 1
    or not exists (
      select 1 from public.obtenir_auteurs_demandes_depenses()
      where employe_id = current_setting('test.vendeur_id')::uuid
        and prenom = 'Test' and nom = 'Vendeur'
    ) then
    raise exception 'Auteurs visibles ou isolation des groupes incorrects';
  end if;

  perform set_config('request.jwt.claim.sub', current_setting('test.vendeur_user'), true);
  begin
    perform public.obtenir_auteurs_demandes_depenses();
    raise exception 'Acces vendeur autorise';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.obtenir_auteurs_demandes_depenses();
    raise exception 'Acces sans utilisateur autorise';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;

update public.employes set actif = false
where auth_user_id = current_setting('test.manager_user')::uuid;
set local role authenticated;
do $test_inactif$
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.obtenir_auteurs_demandes_depenses();
    raise exception 'Acces du gestionnaire inactif autorise';
  exception when insufficient_privilege then null;
  end;
end
$test_inactif$;
reset role;

set local role anon;
do $test_anon$
begin
  begin
    perform public.obtenir_auteurs_demandes_depenses();
    raise exception 'Acces anonyme autorise';
  exception when insufficient_privilege then null;
  end;
end
$test_anon$;
reset role;
rollback;
