begin;

create function pg_temp.refuser_parametres_prix()
returns trigger language plpgsql as $function$
begin
  raise exception using errcode = '55000', message = 'Échec simulé des paramètres';
end
$function$;

do $test$
declare
  v_admin uuid := gen_random_uuid();
  v_admin_inactif uuid := gen_random_uuid();
  v_owner uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_livreur uuid := gen_random_uuid();
  v_autre uuid;
  v_local uuid := gen_random_uuid();
  v_etranger uuid := gen_random_uuid();
  v_article_local uuid := gen_random_uuid();
  v_article_etranger uuid := gen_random_uuid();
  v_article_sans_usd uuid := gen_random_uuid();
  v_archive uuid := gen_random_uuid();
  v_code_import text := 'TEST-IMPORT-' || gen_random_uuid();
  v_result jsonb;
begin
  insert into auth.users(id) values
    (v_admin), (v_admin_inactif), (v_owner), (v_manager), (v_vendeur), (v_livreur);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif)
  values
    (gen_random_uuid(), v_admin, 'Test', 'Admin', 'ADMINISTRATEUR', true),
    (gen_random_uuid(), v_admin_inactif, 'Test', 'Admin inactif', 'ADMINISTRATEUR', false),
    (gen_random_uuid(), v_owner, 'Test', 'Proprietaire', 'PROPRIETAIRE', true),
    (gen_random_uuid(), v_manager, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true),
    (gen_random_uuid(), v_vendeur, 'Test', 'Vendeur', 'VENDEUR', true),
    (gen_random_uuid(), v_livreur, 'Test', 'Livreur', 'LIVREUR', true);
  insert into public.fournisseurs(id, nom, localisation) values
    (v_local, 'Local ' || v_local, 'CAMEROUN'),
    (v_etranger, 'Etranger ' || v_etranger, 'ETRANGER');
  insert into public.articles(id, code, nom, prix_vente, prix_achat,
    prix_achat_usd, quantite, fournisseur_id, actif)
  values
    (v_article_local, v_article_local::text, 'Local', 100, 100, null, 0, v_local, true),
    (v_article_etranger, v_article_etranger::text, 'Etranger', 100, 100, 2, 0, v_etranger, true),
    (v_article_sans_usd, v_article_sans_usd::text, 'Sans USD', 100, 100, null, 0, v_etranger, true),
    (v_archive, v_archive::text, 'Archive', 100, 100, 2, 0, v_etranger, false);
  insert into app_private.taux_change_usd(id, taux, coefficient) values (true, 600, 1)
  on conflict (id) do update set taux = 600, coefficient = 1;

  execute 'set local role authenticated';
  foreach v_autre in array array[v_admin_inactif, v_owner, v_manager, v_vendeur, v_livreur] loop
    perform set_config('request.jwt.claim.sub', v_autre::text, true);
    begin
      perform public.definir_taux_change_usd(700);
      raise exception 'Modification du taux interdite';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.definir_coefficient_vente(2);
      raise exception 'Modification du coefficient interdite';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.actualiser_prix_articles_coefficient(700, 2);
      raise exception 'Actualisation interdite';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.actualiser_prix_articles_usd(700);
      raise exception 'Ancienne actualisation interdite';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.actualiser_prix_articles_usd(700, 2);
      raise exception 'Ancienne actualisation avec coefficient interdite';
    exception when insufficient_privilege then null;
    end;
  end loop;
  foreach v_autre in array array[v_admin_inactif, v_manager, v_vendeur, v_livreur] loop
    perform set_config('request.jwt.claim.sub', v_autre::text, true);
    begin
      perform public.get_taux_change_usd();
      raise exception 'Lecture du taux interdite';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.get_coefficient_vente();
      raise exception 'Lecture du coefficient interdite';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.get_taux_change_usd() <> 600 or public.get_coefficient_vente() <> 1 then
    raise exception 'Le propriétaire doit conserver la lecture des paramètres';
  end if;
  begin
    perform public.importer_articles_usd(
      jsonb_build_array(jsonb_build_object('code', v_code_import, 'nom', 'Import',
        'quantite', 1, 'prix_achat_usd', 1)), v_etranger, 700
    );
    raise exception 'Un import avec un taux périmé doit être refusé';
  exception when object_not_in_prerequisite_state then null;
  end;
  execute 'reset role';
  if exists (select 1 from public.articles where code = v_code_import) then
    raise exception 'Un import refusé ne doit pas laisser de modification';
  end if;
  execute 'set local role authenticated';
  if public.importer_articles_usd(
    jsonb_build_array(jsonb_build_object('code', v_code_import, 'nom', 'Import',
      'quantite', 1, 'prix_achat_usd', 1)), v_etranger, 600
  ) <> 1 then
    raise exception 'L’import au taux global doit rester possible';
  end if;
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  v_result := public.actualiser_prix_articles_coefficient(700, 2);
  if (v_result ->> 'modifies')::integer < 3 or (v_result ->> 'sans_usd')::integer < 1
    or public.get_taux_change_usd() <> 700 or public.get_coefficient_vente() <> 2 then
    raise exception 'Le taux, le coefficient et les prix doivent être actualisés ensemble';
  end if;
  execute 'reset role';
  if not exists (select 1 from public.articles where id = v_article_local
      and prix_achat = 100 and prix_vente = 200 and prix_achat_usd = round(100::numeric / 700, 6))
    or not exists (select 1 from public.articles where id = v_article_etranger
      and prix_achat = 1400 and prix_vente = 2800 and prix_achat_usd = 2)
    or not exists (select 1 from public.articles where id in (v_archive, v_article_sans_usd)
      group by prix_vente having prix_vente = 100 and count(*) = 2)
    or not exists (select 1 from app_private.journal_audit_global
      where acteur_auth_id = v_admin and action = 'PARAMETRES_PRIX_MODIFIES'
        and (apres ->> 'taux')::numeric = 700 and (apres ->> 'coefficient')::numeric = 2)
    or not exists (select 1 from app_private.journal_audit_global
      where acteur_auth_id = v_admin and action = 'PRIX_ARTICLE_MODIFIE'
        and objet_id = v_article_etranger and (apres ->> 'prix_vente')::integer = 2800) then
    raise exception 'Les prix, exclusions ou événements d’audit sont incorrects';
  end if;
  execute 'set local role authenticated';
  begin
    perform public.actualiser_prix_articles_coefficient(1000000000, 1000000);
    raise exception 'Un dépassement de prix doit être refusé';
  exception when numeric_value_out_of_range then null;
  end;
  begin
    perform public.actualiser_prix_articles_coefficient(700.0000001, 2);
    raise exception 'Un taux trop précis doit être refusé';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.actualiser_prix_articles_coefficient(700, 0);
    raise exception 'Un coefficient nul doit être refusé';
  exception when invalid_parameter_value then null;
  end;
  if public.get_taux_change_usd() <> 700 or public.get_coefficient_vente() <> 2 then
    raise exception 'Un échec doit annuler tous les paramètres';
  end if;
  execute 'reset role';
  execute 'create trigger test_refuser_parametres_prix before update on app_private.taux_change_usd
    for each row execute function pg_temp.refuser_parametres_prix()';
  execute 'set local role authenticated';
  begin
    perform public.actualiser_prix_articles_coefficient(800, 4);
    raise exception 'Une erreur des paramètres doit interrompre l’actualisation';
  exception when object_not_in_prerequisite_state then null;
  end;
  execute 'reset role';
  execute 'drop trigger test_refuser_parametres_prix on app_private.taux_change_usd';
  if not exists (select 1 from public.articles where id = v_article_etranger
      and prix_achat = 1400 and prix_vente = 2800)
    or (select taux from app_private.taux_change_usd where id) <> 700
    or (select coefficient from app_private.taux_change_usd where id) <> 2
    or exists (select 1 from app_private.journal_audit_global
      where acteur_auth_id = v_admin and action = 'PRIX_ARTICLE_MODIFIE'
        and objet_id = v_article_etranger and (apres ->> 'prix_vente')::integer = 6400) then
    raise exception 'Une erreur après modification des prix doit tout annuler';
  end if;
  execute 'set local role authenticated';
  perform public.actualiser_prix_articles_usd(600, 2);
  perform public.actualiser_prix_articles_usd(600);
  execute 'reset role';
  if not exists (select 1 from public.articles where id = v_article_etranger
      and prix_achat = 1200 and prix_vente = 3600)
    or (select coefficient from app_private.taux_change_usd where id) <> 2 then
    raise exception 'Les anciennes surcharges doivent conserver leur calcul';
  end if;
  if has_function_privilege('anon', 'public.definir_taux_change_usd(numeric)', 'execute')
    or has_function_privilege('authenticated',
      'app_private.verrouiller_administrateur_prix()', 'execute') then
    raise exception 'Les accès directs non autorisés doivent être interdits';
  end if;
end
$test$;

rollback;
