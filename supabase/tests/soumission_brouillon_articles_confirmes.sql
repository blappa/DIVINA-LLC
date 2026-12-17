begin;

insert into auth.users(id) values
  ('00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000104');
insert into public.employes(id, prenom, nom, role, auth_user_id) values
  ('00000000-0000-4000-8000-000000000201', 'Test', 'Vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000101'),
  ('00000000-0000-4000-8000-000000000202', 'Test', 'Autre', 'VENDEUR', '00000000-0000-4000-8000-000000000102'),
  ('00000000-0000-4000-8000-000000000203', 'Test', 'Gestionnaire', 'GESTIONNAIRE', '00000000-0000-4000-8000-000000000103'),
  ('00000000-0000-4000-8000-000000000204', 'Test', 'Proprietaire', 'PROPRIETAIRE', '00000000-0000-4000-8000-000000000104');
insert into public.articles(code, nom, prix_vente, quantite) values
  ('TEST-ATOMIQUE-1', 'Confirme', 500, 10),
  ('TEST-ATOMIQUE-2', 'Absent', 300, 10);

set local role authenticated;
do $test$
declare
  v_brouillon jsonb;
  v_commande jsonb;
  v_donnees jsonb := '{
    "client":"Client test",
    "telephone":"",
    "adresse":"Adresse test",
    "frais_livraison":0,
    "assignees":[],
    "lignes":[
      {"code":"TEST-ATOMIQUE-1","quantite":2},
      {"code":"TEST-ATOMIQUE-2","quantite":3}
    ],
    "elements_import_manquants":[
      {"id":"absent-2","type":"articleAbsentSelection","libelle":"Absent","code":"TEST-ATOMIQUE-2","quantite":3}
    ],
    "autoriser_elements_manquants":false,
    "selection_client_confirmee":false
  }'::jsonb;
  v_id uuid;
  v_role text;
  v_auth uuid;
  v_retrait boolean;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
  v_id := (v_brouillon ->> 'id')::uuid;
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 1, '[]', null, null);
    raise exception 'Commande sans autorisation acceptée';
  exception when invalid_parameter_value then null;
  end;
  v_donnees := jsonb_set(v_donnees, '{autoriser_elements_manquants}', 'true');
  perform public.sauver_brouillon_vente(v_id, 1, v_donnees);
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 1, '[]', null, null);
    raise exception 'Version périmée acceptée';
  exception when serialization_failure then null;
  end;
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 2, '[]', 'MOMO', null);
    raise exception 'Paiement non autorisé accepté';
  exception when insufficient_privilege then null;
  end;
  if (select donnees from public.brouillons_vente where id = v_id) is distinct from v_donnees then
    raise exception 'Brouillon modifié après échec';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 2, '[]', null, null);
    raise exception 'Brouillon soumis par un autre vendeur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  v_commande := public.soumettre_brouillon_avec_paiement(v_id, 2, '[]', null, null);
  if (select count(*) from public.commandes_vente_lignes where commande_id = (v_commande ->> 'id')::uuid) <> 1
    or not exists (select 1 from public.commandes_vente_lignes
      where commande_id = (v_commande ->> 'id')::uuid and code = 'TEST-ATOMIQUE-1' and total = 1000)
    or (select donnees from public.brouillons_vente where id = v_id) is distinct from v_donnees then
    raise exception 'Commande ou historique incorrect';
  end if;
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 2, '[]', null, null);
    raise exception 'Brouillon soumis deux fois';
  exception when object_not_in_prerequisite_state then null;
  end;

  v_donnees := jsonb_set(v_donnees, '{lignes}', '[{"code":"TEST-ATOMIQUE-2","quantite":3}]');
  v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
  begin
    perform public.soumettre_brouillon_avec_paiement((v_brouillon ->> 'id')::uuid, 1, '[]', null, null);
    raise exception 'Commande sans article confirmé acceptée';
  exception when invalid_parameter_value then null;
  end;

  v_donnees := jsonb_set(v_donnees, '{lignes}',
    '[{"code":"TEST-ATOMIQUE-1","quantite":0},{"code":" TEST-ATOMIQUE-2 ","quantite":3}]');
  v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
  v_id := (v_brouillon ->> 'id')::uuid;
  begin
    perform public.soumettre_brouillon_avec_paiement(v_id, 1, '[]', null, null);
    raise exception 'Quantité invalide acceptée';
  exception when invalid_parameter_value then null;
  end;
  if (select donnees from public.brouillons_vente where id = v_id) is distinct from v_donnees
    or (select commande_id from public.brouillons_vente where id = v_id) is not null then
    raise exception 'Brouillon modifié après échec de création';
  end if;

  for v_role, v_auth, v_retrait in
    select * from (values
      ('GESTIONNAIRE', '00000000-0000-4000-8000-000000000103'::uuid, false),
      ('PROPRIETAIRE', '00000000-0000-4000-8000-000000000104'::uuid, false),
      ('PROPRIETAIRE', '00000000-0000-4000-8000-000000000104'::uuid, true)
    ) as scenarios(role, auth_id, retrait)
  loop
    perform set_config('request.jwt.claim.sub', v_auth::text, true);
    v_donnees := jsonb_set(v_donnees, '{lignes}',
      '[{"code":"TEST-ATOMIQUE-1","quantite":2,"prix_unitaire":450},{"code":" TEST-ATOMIQUE-2 ","quantite":3,"prix_unitaire":250}]');
    v_donnees := jsonb_set(v_donnees, '{assignees}',
      case when v_role = 'PROPRIETAIRE'
        then '["00000000-0000-4000-8000-000000000201"]'::jsonb else '[]'::jsonb end);
    v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
    v_id := (v_brouillon ->> 'id')::uuid;
    if v_retrait then
      v_commande := public.soumettre_brouillon_avec_retrait(v_id, 1, '[]', 'ESPECES', null);
    else
      v_commande := public.soumettre_brouillon_avec_paiement(
        v_id, 1, '[]', case when v_role = 'PROPRIETAIRE' then 'ESPECES' else null end, null
      );
    end if;
    if (select count(*) from public.commandes_vente_lignes where commande_id = (v_commande ->> 'id')::uuid) <> 1
      or not exists (select 1 from public.commandes_vente_lignes
        where commande_id = (v_commande ->> 'id')::uuid and code = 'TEST-ATOMIQUE-1'
          and total = case when v_role = 'PROPRIETAIRE' then 900 else 1000 end)
      or (select donnees from public.brouillons_vente where id = v_id) is distinct from v_donnees then
      raise exception 'Commande ou historique incorrect pour %', v_role;
    end if;
    if v_retrait and not (select retrait_a_la_livraison from public.commandes_vente
      where id = (v_commande ->> 'id')::uuid) then
      raise exception 'Retrait non conservé';
    end if;
  end loop;
end
$test$;
rollback;
