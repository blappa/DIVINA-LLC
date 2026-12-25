begin;

do $test$
declare
  v_auth uuid := gen_random_uuid();
  v_autre_auth uuid := gen_random_uuid();
  v_auth_sans_groupe uuid := gen_random_uuid();
  v_auth_gestionnaire uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
  v_autre_employe uuid := gen_random_uuid();
  v_sans_groupe uuid := gen_random_uuid();
  v_gestionnaire uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_code text := 'TEST-GROUPE-BON-' || gen_random_uuid()::text;
  v_lignes jsonb;
  v_bon jsonb;
  v_bon_simulation jsonb;
  v_sous_bon jsonb;
  v_ligne uuid;
  v_nombre bigint;
begin
  insert into auth.users(id) values
    (v_auth), (v_autre_auth), (v_auth_sans_groupe), (v_auth_gestionnaire);
  insert into public.groupes(id, label) values
    (v_groupe, v_groupe::text), (v_autre_groupe, v_autre_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_employe, v_auth, 'Test', 'Proprietaire', 'PROPRIETAIRE', true, v_groupe),
    (v_autre_employe, v_autre_auth, 'Test', 'Autre', 'PROPRIETAIRE', true, v_autre_groupe),
    (v_sans_groupe, v_auth_sans_groupe, 'Test', 'Ancien proprietaire', 'PROPRIETAIRE', true, null),
    (v_gestionnaire, v_auth_gestionnaire, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true, v_groupe);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, v_code, 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article, v_code, 'Test', 100, 40, 0, v_fournisseur);
  insert into public.simulations_objectif(
    id, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree
  ) values (v_simulation, v_employe, v_groupe, 1000, current_date, current_date + 7,
    400, 1000, 10, false);
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_simulation, v_article, v_code, 'Test', 40, 100, 0, 1000, 10, 10, 10, 400, 1000);
  v_lignes := jsonb_build_array(
    jsonb_build_object('code', v_code, 'quantite', 3, 'prix_devise', 40),
    jsonb_build_object('code', v_code, 'quantite', 2, 'prix_devise', 40)
  );
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  execute 'set local role authenticated';
  v_bon := public.creer_bon_fournisseur_devise(
    v_fournisseur, current_date, v_lignes, null, v_groupe
  );
  execute 'reset role';
  if not exists (select 1 from public.commandes_fournisseurs
      where id = (v_bon ->> 'id')::uuid and groupe_id = v_groupe)
    or (select count(*) from public.commandes_fournisseurs_lignes
        where commande_id = (v_bon ->> 'id')::uuid) <> 2 then
    raise exception 'Le bon actif et ses lignes multiples doivent être conservés';
  end if;
  select id into strict v_ligne from public.commandes_fournisseurs_lignes
  where commande_id = (v_bon ->> 'id')::uuid and qte_commandee = 3;
  update public.groupes set actif = false where id = v_groupe;
  select count(*) into v_nombre from public.commandes_fournisseurs;

  execute 'set local role authenticated';
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, current_date, v_lignes, null, v_groupe
    );
    raise exception 'Un nouveau bon du groupe désactivé doit être refusé';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_sans_groupe::text, true);
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, current_date, v_lignes, null, v_groupe
    );
    raise exception 'La destination désactivée doit être refusée';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  perform set_config('app.groupe_bon_fournisseur', v_groupe::text, true);
  begin
    perform public.creer_bon_fournisseur_devise(v_fournisseur, current_date, v_lignes, null);
    raise exception 'L’ancienne signature ne doit pas contourner le groupe désactivé';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_autre_auth::text, true);
  begin
    perform public.creer_bon_fournisseur_devise(v_fournisseur, current_date, v_lignes, null);
    raise exception 'L’ancienne signature ne doit pas créer un bon dans un autre groupe';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.creer_bon_fournisseur_simulation(
      v_fournisseur, current_date, v_lignes, null, v_simulation
    );
    raise exception 'Une simulation d’un autre groupe doit rester inaccessible';
  exception when insufficient_privilege then null;
  end;
  perform set_config('app.groupe_bon_fournisseur', '', true);
  perform set_config('request.jwt.claim.sub', v_auth_gestionnaire::text, true);
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, current_date, v_lignes, null, v_groupe
    );
    raise exception 'La création reste réservée au propriétaire';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  if (select count(*) from public.commandes_fournisseurs) <> v_nombre then
    raise exception 'Les créations refusées ne doivent rien enregistrer';
  end if;

  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  perform set_config('app.groupe_bon_fournisseur', v_autre_groupe::text, true);
  execute 'set local role authenticated';
  v_bon_simulation := public.creer_bon_fournisseur_simulation(
    v_fournisseur, current_date, v_lignes, null, v_simulation
  );
  if current_setting('app.groupe_bon_fournisseur', true) <> v_autre_groupe::text then
    raise exception 'Le contexte de groupe antérieur doit être conservé';
  end if;
  v_sous_bon := public.creer_sous_bon_fournisseur(
    (v_bon ->> 'id')::uuid, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1))
  );
  execute 'reset role';
  if not exists (select 1 from public.commandes_fournisseurs
      where id = (v_bon_simulation ->> 'id')::uuid
        and groupe_id = v_groupe and simulation_id = v_simulation)
    or not exists (select 1 from public.simulations_objectif
      where id = v_simulation and bon_commande_cree)
    or not exists (select 1 from public.commandes_fournisseurs
      where id = (v_sous_bon ->> 'id')::uuid
        and bon_principal_id = (v_bon ->> 'id')::uuid and groupe_id = v_groupe) then
    raise exception 'La simulation et le bon existants doivent rester terminables';
  end if;

  perform set_config('app.groupe_bon_fournisseur', '', true);
  update public.groupes set actif = true where id = v_groupe;
  execute 'set local role authenticated';
  perform public.creer_bon_fournisseur_devise(
    v_fournisseur, current_date, v_lignes, null, v_groupe
  );
  execute 'reset role';
  if has_function_privilege('authenticated',
      'app_private.creer_bon_fournisseur_devise_interne(uuid,date,jsonb,numeric)', 'execute')
    or has_function_privilege('authenticated',
      'app_private.creer_bon_simulation_controle(uuid,date,jsonb,numeric,uuid)', 'execute') then
    raise exception 'Les anciens accès internes ne doivent pas contourner les règles';
  end if;
end
$test$;

rollback;
