set local role authenticated;
do $test$
declare
  v_donnees jsonb := '{"client":"Client","telephone":"","adresse":"Adresse","frais_livraison":0,"assignees":[],"lignes":[{"code":"TEST-BROUILLON-VENTE","quantite":1}],"selection_client_confirmee":false}'::jsonb;
  v_vendeur jsonb;
  v_gestionnaire jsonb;
  v_proprietaire jsonb;
  v_commande jsonb;
  v_nombre_commandes bigint;
  v_chemin text := 'articles/commandes/00000000-0000-4000-8000-000000000111/0123456789abcdef0123456789abcdef.jpg';
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
  v_vendeur := public.sauver_brouillon_vente(null, null, v_donnees);
  insert into storage.objects(bucket_id, name) values
    ('brouillons-vente', (v_vendeur ->> 'id') || '/offre.jpg');
  v_donnees := jsonb_set(v_donnees, '{lignes,0,photo_proposition}',
    to_jsonb((v_vendeur ->> 'id') || '/offre.jpg'));
  v_vendeur := public.sauver_brouillon_vente(
    (v_vendeur ->> 'id')::uuid, 1, v_donnees
  );
  v_donnees := v_donnees #- '{lignes,0,photo_proposition}';
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000113', true);
  v_gestionnaire := public.sauver_brouillon_vente(null, null, v_donnees);
  select count(*) into v_nombre_commandes from public.commandes_vente;
  begin
    perform public.creer_commande_vente_avec_photos(
      'Client', '', 'Adresse', 0,
      '[{"code":"TEST-BROUILLON-VENTE","quantite":1}]'::jsonb, '{}'::uuid[],
      jsonb_build_array(jsonb_build_object(
        'code', 'TEST-BROUILLON-VENTE',
        'chemin', 'articles/commandes/00000000-0000-4000-8000-000000000113/0123456789abcdef0123456789abcdef.jpg',
        'empreinte', repeat('a', 64)
      ))
    );
    raise exception 'Photo absente acceptée';
  exception when invalid_parameter_value then null;
  end;
  if (select count(*) from public.commandes_vente) <> v_nombre_commandes then
    raise exception 'La commande invalide n’a pas été annulée';
  end if;
  if exists (select 1 from public.brouillons_vente where id = (v_vendeur ->> 'id')::uuid)
    or exists (select 1 from storage.objects where name = (v_vendeur ->> 'id') || '/offre.jpg') then
    raise exception 'Le gestionnaire voit le brouillon ou la photo d’un autre compte';
  end if;
  begin
    insert into storage.objects(bucket_id, name) values
      ('brouillons-vente', (v_vendeur ->> 'id') || '/autre.jpg');
    raise exception 'Téléversement croisé autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform app_private.ajouter_photos_commande(gen_random_uuid(), '[]'::jsonb);
    raise exception 'Appel direct de la fonction privée autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sauver_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, v_donnees);
    raise exception 'Modification interdite autorisée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.soumettre_brouillon_vente((v_vendeur ->> 'id')::uuid, 1);
    raise exception 'Soumission interdite autorisée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, false);
    raise exception 'Suppression interdite autorisée';
  exception when insufficient_privilege then null;
  end;
  v_commande := public.soumettre_brouillon_vente((v_gestionnaire ->> 'id')::uuid, 1);
  if v_commande ->> 'statut' <> 'A_VALIDER' then
    raise exception 'Soumission directe du brouillon incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000114', true);
  v_proprietaire := public.sauver_brouillon_vente(null, null, v_donnees);
  if exists (select 1 from public.brouillons_vente where id = (v_vendeur ->> 'id')::uuid) then
    raise exception 'Le propriétaire voit un brouillon d’un autre compte';
  end if;
  if not exists (select 1 from public.brouillons_vente where id = (v_proprietaire ->> 'id')::uuid) then
    raise exception 'Le propriétaire ne voit pas son propre brouillon';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
  if exists (select 1 from public.brouillons_vente where id = (v_proprietaire ->> 'id')::uuid) then
    raise exception 'Le vendeur voit le brouillon du propriétaire';
  end if;
  insert into storage.objects(bucket_id, name, owner_id)
    values ('divina-images', v_chemin, auth.uid()::text);
  v_commande := public.soumettre_brouillon_avec_photos(
    (v_vendeur ->> 'id')::uuid, 2,
    jsonb_build_array(jsonb_build_object(
      'code','TEST-BROUILLON-VENTE', 'chemin',v_chemin,
      'empreinte', repeat('a', 64)
    ))
  );
  if not exists (
    select 1 from public.photos_articles as p
    join public.articles as a on a.id = p.article_id
    where a.code = 'TEST-BROUILLON-VENTE' and p.chemin = v_chemin
  ) then
    raise exception 'Photo non ajoutée à la galerie';
  end if;
  insert into storage.objects(bucket_id, name, owner_id)
    values ('divina-images',
      'articles/commandes/00000000-0000-4000-8000-000000000111/1123456789abcdef0123456789abcdef.jpg',
      auth.uid()::text);
  perform public.creer_commande_vente_avec_photos(
    'Client', '', 'Adresse', 0,
    '[{"code":"TEST-BROUILLON-VENTE","quantite":1}]'::jsonb, '{}'::uuid[],
    jsonb_build_array(jsonb_build_object(
      'code', 'TEST-BROUILLON-VENTE',
      'chemin', 'articles/commandes/00000000-0000-4000-8000-000000000111/1123456789abcdef0123456789abcdef.jpg',
      'empreinte', repeat('a', 64)
    ))
  );
  if (select count(*) from public.photos_articles as p
      join public.articles as a on a.id = p.article_id
      where a.code = 'TEST-BROUILLON-VENTE' and p.empreinte_commande = repeat('a', 64)) <> 1 then
    raise exception 'Photo identique insérée plusieurs fois';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000113', true);
  if not exists (
    select 1 from storage.objects where bucket_id = 'brouillons-vente'
      and name = (v_vendeur ->> 'id') || '/offre.jpg'
  ) then
    raise exception 'Photo de commande soumise inaccessible au gestionnaire';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
  if exists (
    select 1 from storage.objects where bucket_id = 'brouillons-vente'
      and name = (v_vendeur ->> 'id') || '/offre.jpg'
  ) then
    raise exception 'Photo de commande accessible à un vendeur non autorisé';
  end if;
end
$test$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000114', true);
select set_config('test.brouillon_role_change', public.sauver_brouillon_vente(null, null,
  '{"client":"Client","telephone":"","adresse":"Adresse","frais_livraison":0,"assignees":[],"lignes":[{"code":"TEST-BROUILLON-VENTE","quantite":1}],"selection_client_confirmee":false}'::jsonb
)->>'id', true);
reset role;
update public.employes set role = 'GESTIONNAIRE'
where auth_user_id = '00000000-0000-4000-8000-000000000114';
set local role authenticated;
select public.supprimer_brouillon_vente(current_setting('test.brouillon_role_change')::uuid, 1, false);
select public.supprimer_brouillon_vente(current_setting('test.brouillon_role_change')::uuid, 1, true);
reset role;
update public.employes set role = 'PROPRIETAIRE'
where auth_user_id = '00000000-0000-4000-8000-000000000114';
