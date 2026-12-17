-- À exécuter après la migration dans une transaction qui sera annulée.
do $test$
declare
  v_auth uuid;
  v_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_code text := 'TEST-REFERENCE-' || gen_random_uuid()::text;
  v_lignes jsonb;
  v_parent1 jsonb;
  v_parent2 jsonb;
  v_sous1 jsonb;
  v_sous2 jsonb;
  v_sous3 jsonb;
  v_dernier jsonb;
  v_repetition jsonb;
  v_ligne1 uuid;
  v_ligne2 uuid;
  v_cle uuid := gen_random_uuid();
  v_numero bigint;
  v_attendue text;
  v_bloque boolean := false;
begin
  if exists (
    select 1 from public.commandes_fournisseurs
    where bon_principal_id is null
      and reference !~ '^CF-[0-9]{6}-[0-9]{7}$'
  ) then raise exception 'Format des références de bons incorrect'; end if;

  select auth_user_id into v_auth from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, v_code);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, v_code, 'CAMEROUN');
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_code, v_code, 200, 100, 0, v_fournisseur);
  v_lignes := jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 10, 'prix_devise', 100));
  select dernier_numero + 1 into strict v_numero from app_private.compteur_bons_fournisseurs where id;
  v_attendue := 'CF-' || lpad((v_numero / 10000000)::text, 6, '0')
    || '-' || lpad((v_numero % 10000000)::text, 7, '0');

  execute 'set local role authenticated';
  v_parent1 := public.creer_bon_fournisseur_devise(v_fournisseur, current_date, v_lignes, null, v_groupe);
  v_parent2 := public.creer_bon_fournisseur_devise(v_fournisseur, current_date, v_lignes, null, v_groupe);
  execute 'reset role';
  if v_parent1 ->> 'reference' is distinct from v_attendue
    or v_parent2 ->> 'reference' is distinct from
      'CF-' || lpad(((v_numero + 1) / 10000000)::text, 6, '0') || '-'
      || lpad(((v_numero + 1) % 10000000)::text, 7, '0')
    or (select reference from public.commandes_fournisseurs
      where id = (v_parent1 ->> 'id')::uuid) is distinct from v_parent1 ->> 'reference'
    or (select reference from public.commandes_fournisseurs
      where id = (v_parent2 ->> 'id')::uuid) is distinct from v_parent2 ->> 'reference' then
    raise exception 'Références des parents ou réponses API incorrectes';
  end if;
  select id into strict v_ligne1 from public.commandes_fournisseurs_lignes
  where commande_id = (v_parent1 ->> 'id')::uuid;
  select id into strict v_ligne2 from public.commandes_fournisseurs_lignes
  where commande_id = (v_parent2 ->> 'id')::uuid;
  execute 'set local role authenticated';
  v_sous1 := public.creer_sous_bon_fournisseur(
    (v_parent1 ->> 'id')::uuid, v_cle,
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1)));
  v_repetition := public.creer_sous_bon_fournisseur(
    (v_parent1 ->> 'id')::uuid, v_cle,
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1)));
  v_sous2 := public.creer_sous_bon_fournisseur(
    (v_parent1 ->> 'id')::uuid, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1)));
  v_sous3 := public.creer_sous_bon_fournisseur(
    (v_parent2 ->> 'id')::uuid, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne2, 'quantite', 1)));
  execute 'reset role';
  if v_sous1 ->> 'reference' is distinct from v_parent1 ->> 'reference' || '/001'
    or v_sous2 ->> 'reference' is distinct from v_parent1 ->> 'reference' || '/002'
    or v_sous3 ->> 'reference' is distinct from v_parent2 ->> 'reference' || '/001'
    or v_repetition is distinct from v_sous1
    or (select reference from public.commandes_fournisseurs
      where id = (v_sous1 ->> 'id')::uuid) is distinct from v_sous1 ->> 'reference'
    or (select reference from public.commandes_fournisseurs
      where id = (v_sous2 ->> 'id')::uuid) is distinct from v_sous2 ->> 'reference'
    or (select reference from public.commandes_fournisseurs
      where id = (v_sous3 ->> 'id')::uuid) is distinct from v_sous3 ->> 'reference' then
    raise exception 'Références des sous-bons, réponses API ou répétition incorrectes';
  end if;
  update app_private.compteurs_sous_bons_fournisseurs set dernier_numero = 998
  where bon_principal_id = (v_parent1 ->> 'id')::uuid;
  execute 'set local role authenticated';
  v_dernier := public.creer_sous_bon_fournisseur(
    (v_parent1 ->> 'id')::uuid, gen_random_uuid(),
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1)));
  execute 'reset role';
  if v_dernier ->> 'reference' is distinct from v_parent1 ->> 'reference' || '/999' then
    raise exception 'Le 999e sous-bon ne porte pas la référence attendue';
  end if;
  begin
    execute 'set local role authenticated';
    perform public.creer_sous_bon_fournisseur(
      (v_parent1 ->> 'id')::uuid, gen_random_uuid(),
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 1)));
  exception when numeric_value_out_of_range then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque then raise exception 'Plus de 999 sous-bons autorisés'; end if;
  if has_function_privilege('authenticated',
    'app_private.creer_sous_bon_fournisseur_avant_numerotation(uuid,uuid,jsonb)', 'execute')
    or has_function_privilege('authenticated',
    'app_private.creer_commande_fournisseur_avant_numerotation(uuid,date,jsonb)', 'execute') then
    raise exception 'Anciennes fonctions accessibles';
  end if;
  if exists (
    select 1 from pg_catalog.pg_trigger
    where tgrelid = 'public.commandes_fournisseurs'::regclass
      and tgname in ('proteger_bon_fournisseur_archive', 'proteger_sous_bon_paye')
      and tgenabled <> 'O'
  ) then raise exception 'Protection des bons désactivée'; end if;
end
$test$;
