-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_owner uuid;
  v_local uuid;
  v_etranger uuid;
  v_article uuid;
  v_achat uuid;
  v_vente uuid;
  v_archivable uuid;
  v_bon uuid;
  v_commande uuid;
  v_ancienne_commande uuid;
  v_commande_livree uuid;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner_user) returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user);
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  insert into public.fournisseurs(nom, localisation)
    values ('Test local ' || gen_random_uuid(), 'CAMEROUN') returning id into v_local;
  insert into public.fournisseurs(nom, localisation)
    values ('Test etranger ' || gen_random_uuid(), 'ETRANGER') returning id into v_etranger;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
    values ('TEST-MOD-' || gen_random_uuid(), 'Test', 1000, 600, 2, v_local)
    returning id into v_article;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('TEST-ACHAT-' || gen_random_uuid(), 'Test achat', 1000, 600, 0)
    returning id into v_achat;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('TEST-VENTE-' || gen_random_uuid(), 'Test vente', 1000, 600, 0)
    returning id into v_vente;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('TEST-ARCHIVE-' || gen_random_uuid(), 'Test archive', 1000, 600, 0)
    returning id into v_archivable;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut)
    values ('TEST-' || gen_random_uuid(), v_local, 'EN_ATTENTE') returning id into v_bon;
  insert into public.commandes_fournisseurs_lignes(commande_id, article_id, code, produit, qte_commandee, prix_achat)
    select v_bon, id, code, nom, 1, 600 from public.articles where id = v_achat;
  insert into public.commandes_vente(reference, cree_par, client, adresse_livraison, statut)
    values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'A_VALIDER')
    returning id into v_commande;
  insert into public.commandes_vente_lignes(commande_id, article_id, code, produit, quantite, prix_unitaire, total)
    select v_commande, id, code, nom, 1, 1000, 1000 from public.articles where id = v_vente;
  insert into public.commandes_vente(reference, cree_par, client, adresse_livraison, statut)
    values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'ANNULEE')
    returning id into v_ancienne_commande;
  insert into public.commandes_vente_lignes(commande_id, article_id, code, produit, quantite, prix_unitaire, total)
    select v_ancienne_commande, id, code, nom, 1, 1000, 1000 from public.articles where id = v_archivable;
  insert into public.commandes_vente(reference, cree_par, client, adresse_livraison, statut)
    values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'LIVREE')
    returning id into v_commande_livree;
  insert into public.commandes_vente_lignes(commande_id, article_id, code, produit, quantite, prix_unitaire, total)
    select v_commande_livree, id, code, nom, 1, 1000, 1000 from public.articles where id = v_archivable;
  perform set_config('test.owner_user', v_owner_user::text, true);
  perform set_config('test.manager_user', v_manager_user::text, true);
  perform set_config('test.local', v_local::text, true);
  perform set_config('test.etranger', v_etranger::text, true);
  perform set_config('test.article', v_article::text, true);
  perform set_config('test.achat', v_achat::text, true);
  perform set_config('test.vente', v_vente::text, true);
  perform set_config('test.archivable', v_archivable::text, true);
  perform set_config('test.ancienne_commande', v_ancienne_commande::text, true);
  perform set_config('test.commande_livree', v_commande_livree::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_code text;
  v_resultat jsonb;
  v_id uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  perform public.definir_taux_change_usd(600);
  select code into v_code from public.articles where id = current_setting('test.article')::uuid;
  v_resultat := public.modifier_article_fournisseur(
    v_code, 'Modifie', 2.5, 2000, current_setting('test.etranger')::uuid,
    current_setting('test.local')::uuid, 600, 'ETRANGER');
  if (v_resultat ->> 'prix_achat')::integer <> 1500
    or (v_resultat ->> 'prix_achat_usd')::numeric <> 2.5
    or v_resultat ->> 'fournisseur_localisation' <> 'ETRANGER' then
    raise exception 'Modification du fournisseur étranger incorrecte : %', v_resultat;
  end if;
  begin
    perform public.modifier_article_fournisseur(
      v_code, 'Test', 500, 2000, current_setting('test.local')::uuid,
      current_setting('test.local')::uuid, 600, 'CAMEROUN');
    raise exception 'Fournisseur périmé accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  v_resultat := public.modifier_article_fournisseur(
    v_code, 'Test', 900, 2000, current_setting('test.local')::uuid,
    current_setting('test.etranger')::uuid, 600, 'CAMEROUN');
  if (v_resultat ->> 'prix_achat')::integer <> 900
    or (v_resultat ->> 'prix_achat_usd')::numeric <> 1.5 then
    raise exception 'Modification du fournisseur local incorrecte : %', v_resultat;
  end if;
  begin
    perform public.archiver_article(v_code);
    raise exception 'Archivage avec stock accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  foreach v_id in array array[current_setting('test.achat')::uuid, current_setting('test.vente')::uuid] loop
    select code into v_code from public.articles where id = v_id;
    begin
      perform public.archiver_article(v_code);
      raise exception 'Archivage avec commande en cours accepté';
    exception when object_not_in_prerequisite_state then null;
    end;
  end loop;
  select code into v_code from public.articles where id = current_setting('test.archivable')::uuid;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.archiver_article(v_code);
    raise exception 'Archivage autorisé au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_article_fournisseur(
      v_code, 'Interdit', 600, 1000, null, null, 600, null);
    raise exception 'Modification autorisée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  perform public.archiver_article(v_code);
  if exists (select 1 from public.get_articles_localisation() a where a.code = v_code) then
    raise exception 'Article archivé toujours visible';
  end if;
end
$test$;
reset role;

do $test$
begin
  if (select fournisseur_id from public.articles where id = current_setting('test.article')::uuid)
    is distinct from current_setting('test.local')::uuid then
    raise exception 'Association fournisseur non enregistrée';
  end if;
  begin
    update public.commandes_vente set statut = 'EN_ATTENTE'
    where id = current_setting('test.ancienne_commande')::uuid;
    raise exception 'Réactivation avec article archivé acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into public.commandes_vente_lignes(
      commande_id, article_id, code, produit, quantite, prix_unitaire, total
    )
    select current_setting('test.ancienne_commande')::uuid, id, code, nom, 1, 1000, 1000
    from public.articles where id = current_setting('test.archivable')::uuid;
    raise exception 'Ajout d’un article archivé à une commande accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  if not exists (
    select 1 from public.articles where id = current_setting('test.archivable')::uuid and actif is false
  ) then
    raise exception 'Historique de l’article non conservé';
  end if;
  update public.commandes_vente set statut = 'RETOUR_DEMANDE'
  where id = current_setting('test.commande_livree')::uuid;
  if not exists (
    select 1 from public.articles where id = current_setting('test.archivable')::uuid and actif is true
  ) then
    raise exception 'Article non réactivé lors du retour';
  end if;
end
$test$;
