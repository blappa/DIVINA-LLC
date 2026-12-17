-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_manager uuid;
  v_local uuid;
  v_etranger uuid;
  v_sans_localisation uuid;
  v_code_local text := 'TEST-' || gen_random_uuid()::text;
  v_code_etranger text := 'TEST-' || gen_random_uuid()::text;
  v_bon jsonb;
  v_prix numeric;
  v_taux numeric;
begin
  select auth_user_id into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.fournisseurs(nom, localisation)
  values ('Test local ' || gen_random_uuid()::text, 'CAMEROUN') returning id into v_local;
  insert into public.fournisseurs(nom, localisation)
  values ('Test étranger ' || gen_random_uuid()::text, 'ETRANGER') returning id into v_etranger;
  insert into public.fournisseurs(nom)
  values ('Test sans localisation ' || gen_random_uuid()::text) returning id into v_sans_localisation;
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values (v_code_local, 'Article local test', 1000, 500, 1.234, 0, v_local);
  insert into public.articles(code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values (v_code_etranger, 'Article étranger test', 1000, 750, 1.234, 0, v_etranger);

  v_bon := public.creer_bon_fournisseur_devise(
    v_local, current_date,
    jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 2, 'prix_devise', '500')),
    null
  );
  select prix_devise into strict v_prix from public.commandes_fournisseurs_lignes
  where commande_id = (v_bon ->> 'id')::uuid;
  if v_bon ->> 'devise' <> 'FCFA' or (v_bon ->> 'total_devise')::numeric <> 1000
    or v_prix <> 500 then
    raise exception 'Le prix local a été converti : %', v_bon;
  end if;
  v_bon := public.creer_bon_fournisseur_devise(
    v_etranger, current_date,
    jsonb_build_array(jsonb_build_object('code', v_code_etranger, 'quantite', 2, 'prix_devise', '1.234')),
    null
  );
  select prix_devise into strict v_prix from public.commandes_fournisseurs_lignes
  where commande_id = (v_bon ->> 'id')::uuid;
  if v_bon ->> 'devise' <> 'USD' or (v_bon ->> 'total_devise')::numeric <> 2.468
    or v_prix <> 1.234 then
    raise exception 'Le prix étranger est incorrect : %', v_bon;
  end if;
  begin
    perform public.creer_bon_fournisseur_devise(
      v_etranger, current_date,
      jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 1, 'prix_devise', '1.234')),
      null
    );
    raise exception 'Article d’un autre fournisseur accepté';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_bon_fournisseur_devise(
      v_local, current_date,
      jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 1, 'prix_devise', '740')),
      null
    );
    raise exception 'Prix périmé accepté';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_bon_fournisseur_devise(
      v_sans_localisation, current_date,
      jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 1, 'prix_devise', '500')),
      null
    );
    raise exception 'Fournisseur sans localisation accepté';
  exception when invalid_parameter_value then null;
  end;
  select taux into v_taux from app_private.taux_change_usd where id;
  if v_taux is not null then
    v_bon := public.creer_bon_fournisseur_devise(
      v_local, current_date,
      jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 1, 'prix_usd', '1.234')),
      v_taux
    );
    if (v_bon ->> 'total_devise')::numeric <> round(1.234 * v_taux) then
      raise exception 'Le comportement des anciennes versions a changé';
    end if;
    begin
      perform public.creer_bon_fournisseur_devise(
        v_local, current_date,
        jsonb_build_array(jsonb_build_object('code', v_code_etranger, 'quantite', 1, 'prix_usd', '1.234')),
        v_taux
      );
      raise exception 'Ancienne version : article d’un autre fournisseur accepté';
    exception when invalid_parameter_value then null;
    end;
  end if;
  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  begin
    perform public.creer_bon_fournisseur_devise(
      v_local, current_date,
      jsonb_build_array(jsonb_build_object('code', v_code_local, 'quantite', 1, 'prix_devise', '500')),
      null
    );
    raise exception 'Création autorisée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
