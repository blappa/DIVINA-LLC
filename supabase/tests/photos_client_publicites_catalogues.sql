-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_manager_user uuid := gen_random_uuid();
  v_other_user uuid := gen_random_uuid();
  v_manager uuid;
  v_publicite uuid;
  v_brouillon uuid := gen_random_uuid();
  v_code text := 'PHOTO-' || gen_random_uuid()::text;
begin
  insert into auth.users(id) values (v_manager_user), (v_other_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user)
  returning id into v_manager;
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Autre', 'GESTIONNAIRE', v_other_user);
  insert into public.publicites(nom, cree_par) values ('Photo', v_manager)
  returning id into v_publicite;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article photo', 100, 50, 5);
  insert into public.publicite_articles(publicite_id, article_code)
  values (v_publicite, v_code);
  insert into storage.objects(bucket_id, name) values
    ('photos-publicites-import', v_publicite::text || '/une.jpg'),
    ('photos-publicites-import', v_publicite::text || '/deux.jpg'),
    ('brouillons-vente', v_brouillon::text || '/une.jpg'),
    ('brouillons-vente', v_brouillon::text || '/deux.jpg');
  perform set_config('test.photos_manager', v_manager_user::text, true);
  perform set_config('test.photos_other', v_other_user::text, true);
  perform set_config('test.photos_publicite', v_publicite::text, true);
  perform set_config('test.photos_brouillon', v_brouillon::text, true);
  perform set_config('test.photos_code', v_code, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_publicite uuid := current_setting('test.photos_publicite')::uuid;
  v_code text := current_setting('test.photos_code');
  v_chemin text := v_publicite::text || '/une.jpg';
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.photos_manager'), true);
  perform public.enregistrer_publicite(
    v_publicite, 'Photo', array[v_code], false, null, '[]'::jsonb,
    jsonb_build_array(jsonb_build_object('code', v_code, 'photo', v_chemin))
  );
  if not exists (
    select 1 from public.publicites
    where id = v_publicite and photos_client_associees -> 0 ->> 'photo' = v_chemin
  ) then raise exception 'Photo non enregistrée dans la publicité'; end if;
  begin
    update public.publicites
    set photos_client_associees = jsonb_build_array(jsonb_build_object('code', v_code, 'photo', gen_random_uuid()::text || '/une.jpg'))
    where id = v_publicite;
    raise exception 'Photo issue d’une autre publicité acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    update public.publicites
    set photos_client_associees = jsonb_build_array(jsonb_build_object('code', 'ABSENT', 'photo', v_chemin))
    where id = v_publicite;
    raise exception 'Photo associée à un article étranger acceptée';
  exception when invalid_parameter_value then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.photos_other'), true);
  update public.publicites set photos_client_associees = '[]'::jsonb where id = v_publicite;
  if found then raise exception 'Modification permise pour une publicité inaccessible'; end if;
end
$test$;
reset role;

do $test$
declare
  v_publicite uuid := current_setting('test.photos_publicite')::uuid;
  v_brouillon uuid := current_setting('test.photos_brouillon')::uuid;
  v_code text := current_setting('test.photos_code');
  v_premiere text := v_brouillon::text || '/une.jpg';
  v_seconde text := v_brouillon::text || '/deux.jpg';
  v_source text := v_publicite::text || '/une.jpg';
  v_donnees jsonb;
  v_resultat jsonb;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.photos_manager'), true);
  v_donnees := jsonb_build_object(
    'lignes', jsonb_build_array(jsonb_build_object(
      'code', v_code, 'photo_selection_client', v_premiere,
      'photos_selection_client_supplementaires', jsonb_build_array(v_seconde)
    ))
  );
  perform app_private.verifier_photos_brouillon(v_brouillon, v_donnees);
  begin
    perform app_private.verifier_photos_brouillon(v_brouillon, jsonb_build_object(
      'lignes', jsonb_build_array(jsonb_build_object(
        'code', v_code, 'photo_selection_client', v_premiere,
        'photos_selection_client_supplementaires', jsonb_build_array(v_premiere)
      ))
    ));
    raise exception 'Photo supplémentaire en double acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform app_private.verifier_photos_brouillon(v_brouillon, jsonb_build_object(
      'lignes', jsonb_build_array(jsonb_build_object(
        'code', v_code, 'photo_selection_client', v_premiere,
        'photos_selection_client_supplementaires', jsonb_build_array(v_source)
      ))
    ));
    raise exception 'Photo de publicité acceptée dans le bucket du catalogue';
  exception when invalid_parameter_value then null;
  end;
  v_donnees := jsonb_build_object(
    'publicite_id', v_publicite::text,
    'lignes', jsonb_build_array(jsonb_build_object('code', v_code)),
    'photos_client_publicite_en_attente', jsonb_build_array(jsonb_build_object('code', v_code, 'photo', v_source))
  );
  perform app_private.verifier_photos_brouillon(v_brouillon, v_donnees);
  v_donnees := v_donnees || jsonb_build_object(
    'client', 'Client', 'telephone', '', 'adresse', 'Adresse',
    'frais_livraison', 0, 'assignees', '[]'::jsonb,
    'lignes', jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1))
  );
  v_resultat := public.sauver_brouillon_vente(null, null, v_donnees);
  begin
    perform public.soumettre_brouillon_vente((v_resultat ->> 'id')::uuid, 1);
    raise exception 'Commande soumise avant la copie des photos';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.photos_other'), true);
  begin
    perform app_private.verifier_photos_brouillon(v_brouillon, v_donnees);
    raise exception 'Photo source accessible à un autre gestionnaire';
  exception when invalid_parameter_value then null;
  end;
end
$test$;
