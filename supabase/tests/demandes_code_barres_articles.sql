begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_auth_vendeur uuid := gen_random_uuid();
  v_auth_gestionnaire uuid := gen_random_uuid();
  v_auth_proprietaire uuid := gen_random_uuid();
  v_auth_livreur uuid := gen_random_uuid();
  v_auth_admin uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_gestionnaire uuid := gen_random_uuid();
  v_proprietaire uuid := gen_random_uuid();
  v_livreur uuid := gen_random_uuid();
  v_admin uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_code text := 'test-' || gen_random_uuid()::text;
  v_demande uuid;
  v_demande_gestionnaire uuid;
  v_demande_proprietaire uuid;
  v_demande_refusee uuid;
  v_nouveau_code text;
  v_nombre integer;
begin
  insert into auth.users(id) values (v_auth_vendeur), (v_auth_gestionnaire),
    (v_auth_proprietaire), (v_auth_livreur), (v_auth_admin);
  insert into public.groupes(id, label) values (v_groupe, v_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_vendeur, v_auth_vendeur, 'Test', 'Vendeur', 'VENDEUR', true, v_groupe),
    (v_gestionnaire, v_auth_gestionnaire, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true, v_groupe),
    (v_proprietaire, v_auth_proprietaire, 'Test', 'Proprietaire', 'PROPRIETAIRE', true, v_groupe),
    (v_livreur, v_auth_livreur, 'Test', 'Livreur', 'LIVREUR', true, v_groupe),
    (v_admin, v_auth_admin, 'Test', 'Administrateur', 'ADMINISTRATEUR', true, null);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, actif, supprime_definitivement)
  values (v_article, v_code, 'Article test', 900, 400, 4, true, false);
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation, -floor(random() * 100000000000000)::bigint - 1,
    v_proprietaire, v_groupe, 900, current_date, current_date + 7,
    400, 900, 1, true
  );
  perform set_config('app_private.synchro_bon_simulation', 'on', true);
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_simulation, v_article, v_code, 'Article test', 400, 900, 4, 900, 1, 1, 1, 400, 900);
  perform set_config('app_private.synchro_bon_simulation', '', true);

  perform set_config('request.jwt.claim.sub', v_auth_vendeur::text, true);
  v_demande := public.demander_nouveau_code_barres(v_code);
  select count(*) into v_nombre
  from public.notifications_demandes_code_barres
  where demande_id = v_demande and employe_id in
    (v_vendeur, v_gestionnaire, v_proprietaire, v_livreur, v_admin);
  if v_nombre <> 5 then
    raise exception 'La demande doit notifier tous les profils et le demandeur';
  end if;
  if not exists (
    select 1 from public.articles where id = v_article and code = v_code and quantite = 4
  ) then
    raise exception 'Une demande ne doit pas modifier le code ou le stock';
  end if;
  begin
    perform public.valider_demande_code_barres(v_demande);
    raise exception 'Le vendeur ne doit pas valider une demande';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.regenerer_code_barres_article(v_code);
    raise exception 'Le vendeur ne doit pas régénérer le code';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.refuser_demande_code_barres(v_demande);
    raise exception 'Le vendeur ne doit pas refuser une demande';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.articles set code = v_code || '-interdit' where id = v_article;
    raise exception 'La modification directe du code doit être interdite';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', v_auth_livreur::text, true);
  execute 'set local role authenticated';
  select count(*) into v_nombre from public.notifications_demandes_code_barres
  where demande_id = v_demande;
  if v_nombre <> 1 then
    raise exception 'Chaque utilisateur doit voir uniquement sa notification';
  end if;
  select count(*) into v_nombre from public.get_demandes_code_barres_articles()
  where demande_id = v_demande and article_code = v_code;
  if v_nombre <> 1 then
    raise exception 'Le livreur doit voir la demande sur la fiche article';
  end if;
  begin
    perform public.demander_nouveau_code_barres(v_code);
    raise exception 'Le livreur ne doit pas créer de demande';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  perform set_config('request.jwt.claim.sub', v_auth_gestionnaire::text, true);
  v_demande_gestionnaire := public.demander_nouveau_code_barres(v_code);
  perform set_config('request.jwt.claim.sub', v_auth_proprietaire::text, true);
  v_demande_proprietaire := public.demander_nouveau_code_barres(v_code);
  v_demande_refusee := public.demander_nouveau_code_barres(v_code);

  perform set_config('request.jwt.claim.sub', v_auth_admin::text, true);
  perform public.refuser_demande_code_barres(v_demande_refusee);
  if not exists (
    select 1 from public.demandes_code_barres_articles
    where id = v_demande_refusee and statut = 'REFUSEE' and traite_par = v_admin
  ) or not exists (
    select 1 from public.articles where id = v_article and code = v_code and quantite = 4
  ) then
    raise exception 'Le refus doit laisser le code et le stock inchangés';
  end if;
  perform set_config('app_private.synchro_bon_simulation', 'test-avant', true);
  v_nouveau_code := public.valider_demande_code_barres(v_demande);
  if current_setting('app_private.synchro_bon_simulation', true)
      is distinct from 'test-avant' then
    raise exception 'Le réglage de synchronisation initial doit être restauré';
  end if;
  if v_nouveau_code = v_code or not exists (
    select 1 from public.articles
    where id = v_article and code = v_nouveau_code and quantite = 4
  ) then
    raise exception 'La validation doit changer le code sans modifier le stock';
  end if;
  if not exists (
    select 1 from public.simulations_objectif_lignes
    where simulation_id = v_simulation and article_id = v_article
      and code = v_nouveau_code and quantite = 1 and cout_total = 400
  ) then
    raise exception 'Le code de la simulation verrouillée doit être synchronisé sans modifier les montants';
  end if;
  if not exists (
    select 1 from public.demandes_code_barres_articles
    where id = v_demande and statut = 'VALIDEE' and nouveau_code = v_nouveau_code
      and traite_par = v_admin
  ) then
    raise exception 'La demande doit être enregistrée comme validée';
  end if;
  select count(*) into v_nombre
  from public.demandes_code_barres_articles
  where id in (v_demande, v_demande_gestionnaire, v_demande_proprietaire)
    and statut = 'VALIDEE' and nouveau_code = v_nouveau_code;
  if v_nombre <> 3 then
    raise exception 'La validation doit traiter les demandes portant sur le même code';
  end if;
  if not exists (
    select 1 from public.demandes_code_barres_articles
    where id = v_demande_refusee and statut = 'REFUSEE' and nouveau_code is null
  ) then
    raise exception 'Une demande refusée doit rester refusée';
  end if;
  begin
    perform public.valider_demande_code_barres(v_demande);
    raise exception 'Une demande ne doit pas être validée deux fois';
  exception when no_data_found then null;
  end;
  begin
    insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
    values (gen_random_uuid(), v_code, 'Ancien code', 900, 400, 0);
    raise exception 'Un ancien code ne doit pas pouvoir être réutilisé';
  exception when unique_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.demander_nouveau_code_barres(v_code);
    raise exception 'Une demande anonyme doit être refusée';
  exception when insufficient_privilege then null;
  end;
end
$test$;

rollback;
