begin;

do $test$
declare
  v_admin uuid := gen_random_uuid();
  v_owner uuid := gen_random_uuid();
  v_gestionnaire uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_livreur uuid := gen_random_uuid();
  v_autre uuid;
  v_article uuid := gen_random_uuid();
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_total bigint;
begin
  insert into auth.users(id) values
    (v_admin), (v_owner), (v_gestionnaire), (v_vendeur), (v_livreur);
  insert into public.groupes(id, label) values
    (v_groupe_a, 'Audit A ' || v_groupe_a::text),
    (v_groupe_b, 'Audit B ' || v_groupe_b::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (gen_random_uuid(), v_admin, 'Audit', 'Admin', 'ADMINISTRATEUR', true, null),
    (gen_random_uuid(), v_owner, 'Audit', 'Proprietaire', 'PROPRIETAIRE', true, v_groupe_a),
    (gen_random_uuid(), v_gestionnaire, 'Audit', 'Gestionnaire', 'GESTIONNAIRE', true, v_groupe_a),
    (gen_random_uuid(), v_vendeur, 'Audit', 'Vendeur', 'VENDEUR', true, v_groupe_a),
    (gen_random_uuid(), v_livreur, 'Audit', 'Livreur', 'LIVREUR', true, v_groupe_a);

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, actif)
  values (v_article, 'TEST-' || v_article::text, 'Article test', 100, 50, null, 10, true);
  update public.articles set prix_vente = 120 where id = v_article;
  update public.articles set prix_vente = 120 where id = v_article;
  insert into public.mouvements_stock(id, article_id, type, variation, motif)
  values
    (gen_random_uuid(), v_article, 'AJUSTEMENT', -2, 'Casse'),
    (gen_random_uuid(), v_article, 'VENTE', -1, null);
  update public.employes set groupe_id = v_groupe_b where auth_user_id = v_gestionnaire;
  insert into app_private.taux_change_usd(id, taux, coefficient) values (true, 600, 2)
  on conflict (id) do update set
    taux = case when app_private.taux_change_usd.taux = 600 then 601 else 600 end,
    coefficient = 2;
  begin
    update public.articles set prix_vente = 140 where id = v_article;
    raise exception 'Annulation test';
  exception when raise_exception then null;
  end;

  select count(*) into v_total from app_private.journal_audit_global
  where acteur_auth_id = v_owner;
  if v_total <> 5 then
    raise exception 'Cinq événements attendus, obtenus : %', v_total;
  end if;
  if not exists (
    select 1 from app_private.journal_audit_global
    where action = 'PRIX_ARTICLE_MODIFIE' and objet_id = v_article
      and (avant ->> 'prix_vente')::integer = 100
      and (apres ->> 'prix_vente')::integer = 120
      and acteur_auth_id = v_owner
  ) or not exists (
    select 1 from app_private.journal_audit_global
    where action = 'STOCK_AJUSTE' and (apres ->> 'variation')::integer = -2
      and apres ->> 'motif' = 'Casse'
  ) or not exists (
    select 1 from app_private.journal_audit_global
    where action = 'TRANSFERT_EMPLOYE'
      and avant ->> 'groupe_id' = v_groupe_a::text
      and apres ->> 'groupe_id' = v_groupe_b::text
      and avant ->> 'groupe' = 'Audit A ' || v_groupe_a::text
      and apres ->> 'groupe' = 'Audit B ' || v_groupe_b::text
  ) then
    raise exception 'Les événements critiques doivent conserver leurs détails';
  end if;

  execute 'set local role authenticated';
  foreach v_autre in array array[v_owner, v_gestionnaire, v_vendeur, v_livreur] loop
    perform set_config('request.jwt.claim.sub', v_autre::text, true);
    begin
      perform public.get_journal_audit_global();
      raise exception 'Seul l’administrateur doit accéder au journal global';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  if (select count(*) from public.get_journal_audit_global()) < 5
    or (select count(*) from public.get_journal_audit_global(2)) <> 2
    or (select count(*) from public.get_journal_audit_global(
      2,
      (select date_action from public.get_journal_audit_global(1)),
      (select id from public.get_journal_audit_global(1))
    )) <> 2 then
    raise exception 'L’administrateur doit consulter et paginer le journal';
  end if;
  begin
    perform public.get_journal_audit_global(101);
    raise exception 'La pagination invalide doit être refusée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.get_journal_audit_global(50, now(), null);
    raise exception 'Un curseur incomplet doit être refusé';
  exception when invalid_parameter_value then null;
  end;
  execute 'reset role';
  update public.employes set actif = false where auth_user_id = v_admin;
  execute 'set local role authenticated';
  begin
    perform public.get_journal_audit_global();
    raise exception 'Un administrateur désactivé ne doit pas accéder au journal';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  if has_table_privilege('authenticated', 'app_private.journal_audit_global', 'select')
    or has_table_privilege('authenticated', 'app_private.journal_audit_global', 'insert')
    or has_function_privilege('anon', 'public.get_journal_audit_global(integer, timestamptz, bigint)', 'execute') then
    raise exception 'Les accès directs et anonymes doivent être interdits';
  end if;
end
$test$;

rollback;
