-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_other_user uuid := gen_random_uuid();
  v_owner uuid;
  v_manager uuid;
  v_other uuid;
  v_owner_ad uuid;
  v_manager_ad uuid;
  v_private_ad uuid;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user), (v_other_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner_user) returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Alice', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user) returning id into v_manager;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Bob', 'Autre', 'GESTIONNAIRE', v_other_user) returning id into v_other;
  insert into public.publicites(nom, cree_par, assigned_to)
  values ('Test propriétaire', v_owner, v_manager) returning id into v_owner_ad;
  insert into public.publicites(nom, cree_par, assigned_to)
  values ('Test gestionnaire', v_manager, v_other) returning id into v_manager_ad;
  insert into public.publicites(nom, cree_par)
  values ('Test privé', v_other) returning id into v_private_ad;
  perform set_config('test.owner_user', v_owner_user::text, true);
  perform set_config('test.manager_user', v_manager_user::text, true);
  perform set_config('test.owner_ad', v_owner_ad::text, true);
  perform set_config('test.manager_ad', v_manager_ad::text, true);
  perform set_config('test.private_ad', v_private_ad::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_count integer;
begin
  if has_function_privilege('anon', 'public.get_noms_gestionnaires_publicites()', 'execute') then
    raise exception 'Les noms sont accessibles aux anonymes';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if not exists (
    select 1 from public.get_noms_gestionnaires_publicites()
    where publicite_id = current_setting('test.owner_ad')::uuid
      and nom = 'Gestionnaire' and prenom = 'Alice'
      and createur_nom = 'Proprietaire' and createur_prenom = 'Test'
  ) or not exists (
    select 1 from public.get_noms_gestionnaires_publicites()
    where publicite_id = current_setting('test.manager_ad')::uuid
      and nom = 'Autre' and prenom = 'Bob'
  ) or exists (
    select 1 from public.get_noms_gestionnaires_publicites()
    where publicite_id = current_setting('test.private_ad')::uuid
  ) then
    raise exception 'Visibilité des noms incorrecte pour le gestionnaire';
  end if;
  delete from public.publicites where id = current_setting('test.owner_ad')::uuid;
  get diagnostics v_count = row_count;
  if v_count <> 0 then
    raise exception 'Le gestionnaire a supprimé une publicité assignée mais non créée par lui';
  end if;
  delete from public.publicites where id = current_setting('test.manager_ad')::uuid;
  get diagnostics v_count = row_count;
  if v_count <> 1 then
    raise exception 'Le gestionnaire ne peut pas supprimer sa publicité';
  end if;

  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  if not exists (
    select 1 from public.get_noms_gestionnaires_publicites()
    where publicite_id = current_setting('test.private_ad')::uuid
  ) then
    raise exception 'Publicité invisible au propriétaire';
  end if;
  delete from public.publicites where id = current_setting('test.owner_ad')::uuid;
  get diagnostics v_count = row_count;
  if v_count <> 1 or exists (
    select 1 from public.publicites where id = current_setting('test.owner_ad')::uuid
  ) then
    raise exception 'Le propriétaire ne peut pas supprimer sa publicité';
  end if;
end
$test$;
reset role;
