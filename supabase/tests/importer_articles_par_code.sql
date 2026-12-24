-- À exécuter uniquement sur une base de test.
begin;

do $test$
declare
  v_auth uuid := gen_random_uuid();
  v_manager_auth uuid := gen_random_uuid();
  v_owner uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_code text := 'TEST-IMPORT-' || gen_random_uuid();
  v_resultat jsonb;
  v_import uuid;
  v_ligne uuid;
  v_nouveau_nom text := 'TEST-NOM-' || gen_random_uuid();
  v_source text := 'articles/galerie/source_' || gen_random_uuid() || '.jpg';
  v_photo1 text := 'articles/galerie/import_' || gen_random_uuid() || '.jpg';
  v_photo2 text := 'articles/galerie/import_' || gen_random_uuid() || '.jpg';
  v_photo_initiale text := 'articles/galerie/ancienne_' || gen_random_uuid() || '.jpg';
  v_refuse boolean;
begin
  insert into app_private.taux_change_usd(id, taux)
  values (true, 650) on conflict (id) do update set taux = excluded.taux;
  insert into auth.users(id) values (v_auth), (v_manager_auth);
  insert into public.employes(id, prenom, nom, role, actif, auth_user_id)
  values
    (v_owner, 'Test', 'Import', 'PROPRIETAIRE', true, v_auth),
    (gen_random_uuid(), 'Test', 'Gestion', 'GESTIONNAIRE', true, v_manager_auth);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'TEST-' || v_fournisseur, 'CAMEROUN');
  insert into storage.objects(bucket_id, name, owner_id)
  values ('divina-images', v_photo1, v_auth::text),
         ('divina-images', v_photo2, v_auth::text),
         ('divina-images', v_source, v_auth::text);
  insert into public.articles(
    id, code, nom, categorie, quantite, prix_achat, prix_vente, fournisseur_id, image_url
  ) values (
    v_article, v_code, 'Article existant', 'Divers', 4, 400, 900, v_fournisseur, v_photo_initiale
  );
  delete from public.photos_articles where article_id = v_article;
  insert into public.photos_articles(article_id, chemin) values (v_article, v_source);

  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  execute 'set local role authenticated';
  v_resultat := public.importer_articles_par_code(
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 7))
  );
  if (v_resultat ->> 'crees')::integer <> 0
    or (v_resultat ->> 'modifies')::integer <> 1
    or (v_resultat ->> 'en_attente')::integer <> 0 then
    raise exception 'Résultat incorrect : %', v_resultat;
  end if;
  execute 'reset role';
  if not exists (
    select 1 from public.articles where id = v_article
      and nom = 'Article existant' and quantite = 7
      and prix_achat = 400 and prix_vente = 900
  ) or not exists (
    select 1 from public.mouvements_stock where article_id = v_article
      and type = 'AJUSTEMENT' and variation = 3
  ) or (select count(*) from public.photos_articles where article_id = v_article) <> 1
  or (select image_url from public.articles where id = v_article) <> v_photo_initiale
  then raise exception 'Mise à jour, historique ou verrouillage de galerie incorrect'; end if;

  execute 'set local role authenticated';
  v_resultat := public.importer_articles_par_code(
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', null))
  );
  if (v_resultat ->> 'en_attente')::integer <> 1
    or (select quantite from public.articles where id = v_article) <> 7 then
    raise exception 'Quantité invalide non mise en quarantaine';
  end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object('code', v_code, 'quantite', 8, 'photo_correspondante', v_source)
  ));
  if (v_resultat ->> 'modifies')::integer <> 1
    or (select image_url from public.articles where id = v_article) <> v_source
    or (select quantite from public.articles where id = v_article) <> 8 then
    raise exception 'Photo correspondante non associée : %', v_resultat;
  end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object('code', v_code, 'quantite', 9, 'photo_identifiant', v_photo2, 'photo_chemin', v_photo2)
  ));
  v_import := (v_resultat ->> 'import_id')::uuid;
  select id into v_ligne from public.import_articles_lignes
  where import_id = v_import and raison = 'PHOTO_DIFFERENTE'
    and detail = 'Code-barres trouvé, mais la photo importée ne correspond à aucune photo de la galerie.';
  if v_ligne is null or (select quantite from public.articles where id = v_article) <> 8 then
    raise exception 'Photo différente non mise en attente : %', v_resultat;
  end if;
  perform public.traiter_ligne_import_article(v_ligne, 'METTRE_A_JOUR');
  if (select quantite from public.articles where id = v_article) <> 9
    or not exists (select 1 from public.photos_articles where article_id = v_article and chemin = v_photo2) then
    raise exception 'Validation de la photo différente incorrecte';
  end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object(
      'nom', v_nouveau_nom, 'quantite', 1,
      'fournisseur', 'TEST-' || v_fournisseur, 'prix_montant', '400'
    )
  ), 650);
  if (v_resultat ->> 'crees')::integer <> 1 then
    raise exception 'Création sans code échouée : %', v_resultat;
  end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object(
      'nom', v_nouveau_nom, 'quantite', 1,
      'fournisseur', 'TEST-' || v_fournisseur, 'prix_montant', '400'
    )
  ), 650);
  v_import := (v_resultat ->> 'import_id')::uuid;
  if (v_resultat ->> 'crees')::integer <> 1
    or (select count(*) from public.articles where nom = v_nouveau_nom) <> 2 then
    raise exception 'Création sans code similaire incorrecte : %', v_resultat;
  end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object(
      'nom', 'Sans code avec photo', 'quantite', 1,
      'fournisseur', 'TEST-' || v_fournisseur, 'prix_montant', '400',
      'photo_chemin', v_photo1, 'photo_identifiant', v_photo1
    )
  ), 650);
  if (v_resultat ->> 'crees')::integer <> 1 or not exists (
    select 1 from public.articles a join public.photos_articles p on p.article_id = a.id
    where a.nom = 'Sans code avec photo' and p.chemin = v_photo1
  ) then raise exception 'Création sans code avec photo incorrecte : %', v_resultat; end if;
  v_resultat := public.importer_articles_par_code(
    jsonb_build_array(jsonb_build_object('code', 'NOUVEAU-' || v_code, 'quantite', 1))
  );
  if (v_resultat ->> 'en_attente')::integer <> 1 then
    raise exception 'Code inconnu non mis en attente';
  end if;
  v_import := (v_resultat ->> 'import_id')::uuid;
  select id into v_ligne from public.import_articles_lignes
  where import_id = v_import and raison = 'CODE_INCONNU'
    and detail = 'Code-barres introuvable dans le système.';
  if v_ligne is null then raise exception 'Motif de code inconnu incorrect'; end if;
  v_resultat := public.importer_articles_par_code(jsonb_build_array(
    jsonb_build_object(
      'code', 'NOUVEAU-AVEC-PHOTO-' || v_code, 'nom', 'Article avec photo',
      'quantite', 1, 'fournisseur', 'TEST-' || v_fournisseur,
      'prix_montant', '400', 'photo_correspondante', v_source
    )
  ), 650);
  select id into v_ligne from public.import_articles_lignes
  where import_id = (v_resultat ->> 'import_id')::uuid and raison = 'CODE_INCONNU';
  perform public.traiter_ligne_import_article(v_ligne, 'CREER', null, '{}', 650);
  if not exists (
    select 1 from public.articles a join public.photos_articles p on p.article_id = a.id
    where a.code = 'NOUVEAU-AVEC-PHOTO-' || v_code
      and a.image_url = v_source and p.chemin = v_source
  ) then raise exception 'Photo correspondante perdue à la validation'; end if;
  v_import := (v_resultat ->> 'import_id')::uuid;
  perform set_config('request.jwt.claim.sub', v_manager_auth::text, true);
  if exists (select 1 from public.import_articles_lignes where import_id = v_import) then
    raise exception 'Rapport visible au gestionnaire';
  end if;
  v_refuse := false;
  begin
    perform public.importer_articles_par_code(
      jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1))
    );
  exception when insufficient_privilege then v_refuse := true;
  end;
  if not v_refuse then raise exception 'Import autorisé au gestionnaire'; end if;
  v_refuse := false;
  begin
    perform public.traiter_ligne_import_article(v_ligne, 'IGNORER');
  exception when insufficient_privilege then v_refuse := true;
  end;
  if not v_refuse then raise exception 'Rapport modifiable par un gestionnaire'; end if;
end
$test$;

rollback;
