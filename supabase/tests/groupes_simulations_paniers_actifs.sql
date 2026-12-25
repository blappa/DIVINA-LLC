begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
  v_autre_employe uuid := gen_random_uuid();
  v_auth uuid := gen_random_uuid();
  v_autre_auth uuid := gen_random_uuid();
  v_auth_sans_groupe uuid := gen_random_uuid();
  v_sans_groupe uuid := gen_random_uuid();
  v_auth_gestionnaire uuid := gen_random_uuid();
  v_gestionnaire uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_panier uuid := gen_random_uuid();
  v_simulation_rpc uuid;
  v_simulation_criteres uuid;
  v_objectifs bigint;
  v_lignes jsonb := jsonb_build_array(jsonb_build_object(
    'code', 'TEST-' || gen_random_uuid(), 'produit', 'Test',
    'prix_achat', 40, 'prix_vente', 100, 'stock', 0,
    'part_cible', 1000, 'quantite', 10, 'par_semaine', 10, 'a_commander', 10
  ));
begin
  insert into auth.users(id) values (v_auth), (v_autre_auth), (v_auth_sans_groupe), (v_auth_gestionnaire);
  insert into public.groupes(id, label) values
    (v_groupe, v_groupe::text), (v_autre_groupe, v_autre_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_employe, v_auth, 'Test', 'Groupe', 'PROPRIETAIRE', true, v_groupe),
    (v_autre_employe, v_autre_auth, 'Test', 'Autre', 'PROPRIETAIRE', true, v_autre_groupe),
    (v_sans_groupe, v_auth_sans_groupe, 'Test', 'Ancien propriétaire', 'PROPRIETAIRE', true, null),
    (v_gestionnaire, v_auth_gestionnaire, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true, v_groupe);

  insert into public.simulations_objectif(
    id, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) values (v_simulation, v_employe, v_groupe, 1000, current_date,
    current_date + 7, 400, 1000, 10);
  insert into app_private.paniers_partages(
    id, createur, groupe_id, invitation_hash, fermeture_hash
  ) values (v_panier, v_employe, v_groupe, decode('01', 'hex'), decode('02', 'hex'));
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  execute 'set local role authenticated';
  v_simulation_rpc := public.enregistrer_simulation_avec_groupe(
    null, 1000, current_date, current_date + 7, 400, 1000, 10,
    v_lignes, null, v_groupe, 'QUOTIDIENNE', true
  );
  v_simulation_criteres := public.enregistrer_simulation_avec_groupe(
    null, 1000, current_date, current_date + 7, 400, 1000, 10,
    jsonb_set(v_lignes, '{0,code}', to_jsonb('TEST-' || gen_random_uuid()::text)),
    '{"type":"test"}', v_groupe, 'QUOTIDIENNE', true
  );
  execute 'reset role';
  if not exists (select 1 from public.simulations_objectif
      where id = v_simulation_rpc and groupe_id = v_groupe)
    or not exists (select 1 from public.simulations_objectif
      where id = v_simulation_criteres and groupe_id = v_groupe
        and criteres_selection = '{"type":"test"}'::jsonb) then
    raise exception 'Les simulations doivent hériter du groupe et conserver leurs critères';
  end if;

  perform set_config('request.jwt.claim.sub', v_auth_gestionnaire::text, true);
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_simulation_avec_groupe(
      null, 1000, current_date, current_date + 7, 400, 1000, 10,
      v_lignes, null, v_groupe, 'QUOTIDIENNE', true
    );
    raise exception 'La création reste réservée au propriétaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.enregistrer_simulation_avec_groupe(
      null, 1000, current_date, current_date + 7, 400, 1000, 10,
      v_lignes, null, v_groupe, 'QUOTIDIENNE', true
    );
    raise exception 'La création anonyme doit être refusée';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  update public.groupes set actif = false where id = v_groupe;

  select count(*) into v_objectifs from public.objectifs_ca;
  perform set_config('request.jwt.claim.sub', v_auth_sans_groupe::text, true);
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_simulation_avec_groupe(
      null, 1000, current_date, current_date + 7, 400, 1000, 10,
      v_lignes, null, v_groupe, 'QUOTIDIENNE', true
    );
    raise exception 'Le groupe de destination désactivé doit être refusé avant création';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  execute 'reset role';
  if (select count(*) from public.objectifs_ca) <> v_objectifs then
    raise exception 'Une simulation refusée ne doit pas créer un objectif';
  end if;

  perform set_config('request.jwt.claim.sub', v_autre_auth::text, true);
  begin
    insert into public.simulations_objectif(
      cree_par, montant_cible, debut, fin, cout_achat_total, revenu_prevu_total, quantite_totale
    ) values (v_employe, 1000, current_date, current_date + 7, 400, 1000, 10);
    raise exception 'La simulation du créateur désactivé doit être refusée';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  begin
    insert into app_private.paniers_partages(createur, groupe_id, invitation_hash, fermeture_hash)
    values (v_employe, v_autre_groupe, decode('03', 'hex'), decode('04', 'hex'));
    raise exception 'Le panier du créateur désactivé doit être refusé';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  begin
    insert into public.simulations_objectif(
      cree_par, groupe_id, montant_cible, debut, fin,
      cout_achat_total, revenu_prevu_total, quantite_totale
    ) values (v_autre_employe, v_groupe, 1000, current_date, current_date + 7, 400, 1000, 10);
    raise exception 'Une simulation destinée au groupe désactivé doit être refusée';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  begin
    insert into app_private.paniers_partages(createur, groupe_id, invitation_hash, fermeture_hash)
    values (v_autre_employe, v_groupe, decode('03', 'hex'), decode('04', 'hex'));
    raise exception 'Un panier destiné au groupe désactivé doit être refusé';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  begin
    insert into public.simulations_objectif(
      cree_par, montant_cible, debut, fin, cout_achat_total, revenu_prevu_total, quantite_totale
    ) values (v_autre_employe, 1000, current_date, current_date + 7, 400, 1000, 10);
    raise exception 'Un acteur désactivé ne doit pas créer de simulation pour autrui';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  begin
    insert into app_private.paniers_partages(createur, groupe_id, invitation_hash, fermeture_hash)
    values (v_autre_employe, v_autre_groupe, decode('03', 'hex'), decode('04', 'hex'));
    raise exception 'Un acteur désactivé ne doit pas créer de panier pour autrui';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;

  update public.simulations_objectif set montant_cible = 1200 where id = v_simulation;
  update app_private.paniers_partages set ferme = true where id = v_panier;
  if not exists (select 1 from public.simulations_objectif
      where id = v_simulation and montant_cible = 1200)
    or not exists (select 1 from app_private.paniers_partages
      where id = v_panier and ferme) then
    raise exception 'Les opérations existantes doivent pouvoir être terminées';
  end if;

  update public.groupes set actif = true where id = v_groupe;
  insert into public.simulations_objectif(
    cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) values (v_employe, v_groupe, 1000, current_date, current_date + 7, 400, 1000, 10);
  insert into app_private.paniers_partages(createur, groupe_id, invitation_hash, fermeture_hash)
  values (v_employe, v_groupe, decode('03', 'hex'), decode('04', 'hex'));

  if has_function_privilege('authenticated',
      'app_private.verifier_groupe_nouvelle_operation(uuid)', 'execute') then
    raise exception 'Le contrôle interne ne doit pas être exposé';
  end if;
end
$test$;

rollback;
