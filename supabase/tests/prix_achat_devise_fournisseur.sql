-- Run only inside a transaction that will be rolled back.
insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec0001'),
  ('e53d63e1-1386-4593-bbf1-c9419bec0002');
insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec0011', 'Test', 'Proprietaire', 'PROPRIETAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec0001'),
  ('e53d63e1-1386-4593-bbf1-c9419bec0012', 'Test', 'Gestionnaire', 'GESTIONNAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec0002');
insert into public.fournisseurs (id, nom, localisation) values
  ('e53d63e1-1386-4593-bbf1-c9419bec0021', 'Test devise Cameroun e53d63e1', 'CAMEROUN'),
  ('e53d63e1-1386-4593-bbf1-c9419bec0022', 'Test devise étranger e53d63e1', 'ETRANGER'),
  ('e53d63e1-1386-4593-bbf1-c9419bec0023', 'Test devise inconnue e53d63e1', null);

set local role authenticated;
do $test$
declare
  v_article jsonb;
  v_ligne jsonb;
  v_resultat jsonb;
  v_code_photo text;
begin
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec0001', true);
  perform public.definir_taux_change_usd(600);
  v_article := public.creer_article_devise(
    'TEST-DEV-CM-e53d63e1', 'Test local', 'e53d63e1-1386-4593-bbf1-c9419bec0021',
    750, 600, 'CAMEROUN');
  if (v_article ->> 'prix_achat')::integer <> 750
    or (v_article ->> 'prix_achat_usd')::numeric <> 1.25 then
    raise exception 'Création FCFA incorrecte : %', v_article;
  end if;
  v_article := public.creer_article_devise(
    'TEST-DEV-USD-e53d63e1', 'Test étranger', 'e53d63e1-1386-4593-bbf1-c9419bec0022',
    1.234567, 600, 'ETRANGER');
  if (v_article ->> 'prix_achat')::integer <> 741
    or (v_article ->> 'prix_achat_usd')::numeric <> 1.234567 then
    raise exception 'Création USD incorrecte : %', v_article;
  end if;
  begin
    perform public.creer_article_devise(
      'TEST-DEV-FRACTION-e53d63e1', 'Test', 'e53d63e1-1386-4593-bbf1-c9419bec0021',
      1.5, 600, 'CAMEROUN');
    raise exception 'Prix FCFA fractionnaire accepté';
  exception when invalid_parameter_value then null;
  end;
  insert into storage.objects(bucket_id, name, owner_id)
  values ('divina-images', 'articles/galerie/e53d63e113864593bbf1c9419bec0001.jpg',
    auth.uid()::text);
  v_article := public.creer_article_photo_bon_devise(
    'e53d63e1-1386-4593-bbf1-c9419bec0022', 'Photo test', 1.25, 3000,
    600, 'ETRANGER', 'articles/galerie/e53d63e113864593bbf1c9419bec0001.jpg');
  v_code_photo := v_article ->> 'code';
  if v_code_photo is null or (v_article ->> 'prix_achat')::integer <> 750
    or (v_article ->> 'prix_achat_usd')::numeric <> 1.25 then
    raise exception 'Création photo incorrecte : %', v_article;
  end if;
  begin
    perform public.modifier_details_article_devise(
      'TEST-DEV-USD-e53d63e1', 'Test', 2, 1000, 599, 'ETRANGER');
    raise exception 'Taux périmé accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.modifier_details_article_devise(
      'TEST-DEV-USD-e53d63e1', 'Test', 2, 1000, 600, 'CAMEROUN');
    raise exception 'Localisation périmée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  v_article := public.modifier_details_article_devise(
    'TEST-DEV-USD-e53d63e1', 'Test étranger', 2.5, 2000, 600, 'ETRANGER');
  if (v_article ->> 'prix_achat')::integer <> 1500 then
    raise exception 'Modification USD incorrecte : %', v_article;
  end if;
  v_resultat := public.enregistrer_approvisionnement_devise(
    'TEST-DEV-USD-e53d63e1', 2, 'e53d63e1-1386-4593-bbf1-c9419bec0021',
    '01/01/2026', 900, 600, 'CAMEROUN');
  if (v_resultat ->> 'prix_achat')::integer <> 900
    or (v_resultat ->> 'prix_achat_usd')::numeric <> 1.5
    or v_resultat ->> 'fournisseur_localisation' <> 'CAMEROUN' then
    raise exception 'Approvisionnement incorrect : %', v_resultat;
  end if;
  if public.importer_articles_devise(
    '[{"code":"TEST-DEV-IMPORT-e53d63e1","nom":"Import","quantite":1,"prix_montant":"601"}]'::jsonb,
    'e53d63e1-1386-4593-bbf1-c9419bec0023', 600, null) <> 1 then
    raise exception 'Import incorrect';
  end if;
  select value into v_ligne from public.get_articles_localisation() value
  where value ->> 'code' = 'TEST-DEV-IMPORT-e53d63e1';
  if v_ligne is null or (v_ligne ->> 'prix_achat')::integer <> 601
    or (v_ligne ->> 'prix_achat_usd')::numeric <> 1.001667 then
    raise exception 'Conversion import incorrecte : %', v_ligne;
  end if;
  perform public.actualiser_prix_articles_coefficient(700, 4);
  select value into v_ligne from public.get_articles_localisation() value
  where value ->> 'code' = 'TEST-DEV-CM-e53d63e1';
  if v_ligne is null or (v_ligne ->> 'prix_achat')::integer <> 750
    or (v_ligne ->> 'prix_vente')::integer <> 3000 then
    raise exception 'Prix FCFA modifié lors de l’actualisation : %', v_ligne;
  end if;
  select value into v_ligne from public.get_articles_localisation() value
  where value ->> 'code' = v_code_photo;
  if v_ligne is null or (v_ligne ->> 'prix_achat')::integer <> 875
    or (v_ligne ->> 'prix_vente')::integer <> 3500 then
    raise exception 'Actualisation USD incorrecte : %', v_ligne;
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec0002', true);
  select value into v_ligne from public.get_articles_localisation() value
  where value ->> 'code' = 'TEST-DEV-CM-e53d63e1';
  if v_ligne is null or v_ligne ->> 'prix_achat' is not null or v_ligne ->> 'prix_achat_usd' is not null then
    raise exception 'Prix d’achat exposé au gestionnaire';
  end if;
  begin
    perform public.creer_article_devise(
      'TEST-DEV-INTERDIT-e53d63e1', 'Interdit', 'e53d63e1-1386-4593-bbf1-c9419bec0021',
      100, 700, 'CAMEROUN');
    raise exception 'Création autorisée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;
