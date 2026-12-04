-- Run only in an isolated test database: these fixtures insert Storage metadata.
insert into auth.users (id) values
  ('00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000104'),
  ('00000000-0000-4000-8000-000000000105');

insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('00000000-0000-4000-8000-000000000201', 'Test', 'Vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000202', 'Test', 'Autre', 'VENDEUR', '00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000203', 'Test', 'Gestionnaire', 'GESTIONNAIRE', '00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000204', 'Test', 'Livreur', 'LIVREUR', '00000000-0000-4000-8000-000000000104'),
  ('00000000-0000-4000-8000-000000000205', 'Test', 'Proprietaire', 'PROPRIETAIRE', '00000000-0000-4000-8000-000000000105');

insert into public.articles (code, nom, prix_vente, quantite)
values ('TEST-BROUILLON-VENTE', 'Article test', 500, 10);

set local role authenticated;
do $test$
declare
  v_brouillon jsonb;
  v_autre_brouillon jsonb;
  v_brouillon_proprietaire jsonb;
  v_donnees_proprietaire jsonb;
  v_commande jsonb;
  v_donnees jsonb := '{
    "client":"Client test",
    "telephone":"",
    "adresse":"Adresse test",
    "frais_livraison":0,
    "assignees":[],
    "lignes":[{"code":"TEST-BROUILLON-VENTE","quantite":2}],
    "selection_client_confirmee":false
  }'::jsonb;
  v_count integer;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
  if (v_brouillon ->> 'version')::integer <> 1 then
    raise exception 'Version initiale incorrecte';
  end if;
  if exists (select 1 from public.commandes_vente where client = 'Client test') then
    raise exception 'Le brouillon a créé une commande prématurément';
  end if;
  begin
    perform public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 1);
    raise exception 'Brouillon sans sélection soumis';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.sauver_brouillon_vente(
      (v_brouillon ->> 'id')::uuid, 1,
      jsonb_set(v_donnees, '{selection_client_confirmee}', 'true')
    );
    raise exception 'Sélection sans photos acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.sauver_brouillon_vente(
      (v_brouillon ->> 'id')::uuid, 1,
      jsonb_set(
        v_donnees, '{lignes,0,photo_selection_client}',
        to_jsonb('00000000-0000-4000-8000-000000000999/retour.jpg'::text)
      )
    );
    raise exception 'Photo d’un autre brouillon acceptée';
  exception when invalid_parameter_value then null;
  end;
  insert into storage.objects (bucket_id, name) values
    ('brouillons-vente', (v_brouillon ->> 'id') || '/offre.jpg'),
    ('brouillons-vente', (v_brouillon ->> 'id') || '/retour.jpg');
  v_donnees := jsonb_set(v_donnees, '{selection_client_confirmee}', 'true');
  v_donnees := jsonb_set(
    v_donnees, '{lignes,0,photo_proposition}',
    to_jsonb((v_brouillon ->> 'id') || '/offre.jpg'), true
  );
  v_donnees := jsonb_set(
    v_donnees, '{lignes,0,photo_selection_client}',
    to_jsonb((v_brouillon ->> 'id') || '/retour.jpg'), true
  );
  begin
    perform public.sauver_brouillon_vente(
      (v_brouillon ->> 'id')::uuid, 1,
      jsonb_set(
        v_donnees, '{lignes,0,photo_selection_client}',
        to_jsonb((v_brouillon ->> 'id') || '/inexistante.jpg')
      )
    );
    raise exception 'Photo inexistante acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.sauver_brouillon_vente(
      (v_brouillon ->> 'id')::uuid, 1,
      jsonb_set(
        v_donnees, '{lignes,0,photo_selection_client}',
        to_jsonb((v_brouillon ->> 'id') || '/offre.jpg')
      )
    );
    raise exception 'Même photo utilisée deux fois';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  select count(*) into v_count from public.brouillons_vente
    where id = (v_brouillon ->> 'id')::uuid;
  if v_count <> 0 then raise exception 'Brouillon visible par un autre vendeur'; end if;
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon ->> 'id') || '/%';
  if v_count <> 0 then raise exception 'Photos visibles par un autre vendeur'; end if;
  begin
    insert into storage.objects (bucket_id, name)
    values ('brouillons-vente', (v_brouillon ->> 'id') || '/intrus.jpg');
    raise exception 'Téléversement par un autre vendeur autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.sauver_brouillon_vente((v_brouillon ->> 'id')::uuid, 1, v_donnees);
    raise exception 'Modification interdite autorisée';
  exception when insufficient_privilege then null;
  end;
  v_autre_brouillon := public.sauver_brouillon_vente(
    null, null, jsonb_build_object('lignes', '[]'::jsonb)
  );
  insert into storage.objects (bucket_id, name)
  values ('brouillons-vente', (v_autre_brouillon ->> 'id') || '/autre.jpg');

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  begin
    perform public.sauver_brouillon_vente(
      (v_brouillon ->> 'id')::uuid, 1,
      jsonb_set(
        v_donnees, '{lignes,0,photo_selection_client}',
        to_jsonb((v_autre_brouillon ->> 'id') || '/autre.jpg')
      )
    );
    raise exception 'Photo existante d’un autre brouillon acceptée';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000104', true);
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon ->> 'id') || '/%';
  if v_count <> 0 then raise exception 'Photos visibles par le livreur'; end if;
  begin
    perform public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 1);
    raise exception 'Livreur autorisé à soumettre';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', true);
  select count(*) into v_count from public.brouillons_vente
    where id = (v_brouillon ->> 'id')::uuid;
  if v_count <> 1 then raise exception 'Brouillon non visible par le gestionnaire'; end if;
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon ->> 'id') || '/%';
  if v_count <> 2 then raise exception 'Photos non visibles par le gestionnaire'; end if;
  v_brouillon := public.sauver_brouillon_vente((v_brouillon ->> 'id')::uuid, 1, v_donnees);
  begin
    perform public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 1);
    raise exception 'Version périmée acceptée';
  exception when serialization_failure then null;
  end;
  v_commande := public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 2);
  if v_commande ->> 'statut' <> 'A_VALIDER' then
    raise exception 'Le circuit du vendeur n’a pas été conservé';
  end if;
  if not exists (
    select 1 from public.commandes_vente
    where id = (v_commande ->> 'id')::uuid
      and cree_par = '00000000-0000-4000-8000-000000000201'
  ) then
    raise exception 'Le créateur initial n’a pas été conservé';
  end if;
  if not exists (
    select 1 from public.commandes_vente_lignes
    where commande_id = (v_commande ->> 'id')::uuid
      and code = 'TEST-BROUILLON-VENTE'
      and photo_proposition_url = (v_brouillon ->> 'id') || '/offre.jpg'
      and photo_selection_client_url = (v_brouillon ->> 'id') || '/retour.jpg'
  ) then
    raise exception 'Les photos de la sélection n’ont pas été conservées';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon ->> 'id') || '/%';
  if v_count <> 0 then raise exception 'Photos de la commande visibles par un vendeur non concerné'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon ->> 'id') || '/%';
  if v_count <> 2 then raise exception 'Photos de la commande invisibles pour son créateur'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', true);
  begin
    insert into storage.objects (bucket_id, name)
    values ('brouillons-vente', (v_brouillon ->> 'id') || '/tardive.jpg');
    raise exception 'Téléversement après soumission autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 3);
    raise exception 'Double soumission acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000105', true);
  v_donnees_proprietaire := jsonb_build_object(
    'client', 'Autre client', 'telephone', '', 'adresse', 'Adresse',
    'frais_livraison', 0,
    'assignees', jsonb_build_array('00000000-0000-4000-8000-000000000202'),
    'lignes', jsonb_build_array(jsonb_build_object(
      'code', 'TEST-BROUILLON-VENTE', 'quantite', 1, 'prix_unitaire', 500
    )),
    'selection_client_confirmee', false
  );
  v_brouillon_proprietaire := public.sauver_brouillon_vente(null, null, v_donnees_proprietaire);
  insert into storage.objects (bucket_id, name) values
    ('brouillons-vente', (v_brouillon_proprietaire ->> 'id') || '/offre.jpg'),
    ('brouillons-vente', (v_brouillon_proprietaire ->> 'id') || '/retour.jpg');
  v_donnees_proprietaire := jsonb_set(v_donnees_proprietaire, '{selection_client_confirmee}', 'true');
  v_donnees_proprietaire := jsonb_set(
    v_donnees_proprietaire, '{lignes,0,photo_proposition}',
    to_jsonb((v_brouillon_proprietaire ->> 'id') || '/offre.jpg'), true
  );
  v_donnees_proprietaire := jsonb_set(
    v_donnees_proprietaire, '{lignes,0,photo_selection_client}',
    to_jsonb((v_brouillon_proprietaire ->> 'id') || '/retour.jpg'), true
  );
  v_brouillon_proprietaire := public.sauver_brouillon_vente(
    (v_brouillon_proprietaire ->> 'id')::uuid, 1, v_donnees_proprietaire
  );
  perform public.soumettre_brouillon_vente((v_brouillon_proprietaire ->> 'id')::uuid, 2);
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  select count(*) into v_count from public.brouillons_vente
    where id = (v_brouillon_proprietaire ->> 'id')::uuid;
  if v_count <> 0 then raise exception 'Brouillon du propriétaire visible par un autre vendeur'; end if;
  select count(*) into v_count from storage.objects
    where bucket_id = 'brouillons-vente'
      and name like (v_brouillon_proprietaire ->> 'id') || '/%';
  if v_count <> 2 then raise exception 'Photos de commande invisibles pour le vendeur affecté'; end if;
end
$test$;
reset role;
