begin;

do $test$
declare
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_auth_a uuid := gen_random_uuid();
  v_auth_b uuid := gen_random_uuid();
  v_auth_gestionnaire uuid := gen_random_uuid();
  v_auth_admin uuid := gen_random_uuid();
  v_format_initial jsonb;
begin
  insert into auth.users(id) values
    (v_auth_a), (v_auth_b), (v_auth_gestionnaire), (v_auth_admin);
  insert into public.groupes(id, label) values
    (v_a, 'TEST-A-' || v_a::text), (v_b, 'TEST-B-' || v_b::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (gen_random_uuid(), v_auth_a, 'Test', 'A', 'PROPRIETAIRE', true, v_a),
    (gen_random_uuid(), v_auth_b, 'Test', 'B', 'PROPRIETAIRE', true, v_b),
    (gen_random_uuid(), v_auth_gestionnaire, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true, v_a),
    (gen_random_uuid(), v_auth_admin, 'Test', 'Administrateur', 'ADMINISTRATEUR', true, null);

  perform set_config('request.jwt.claim.sub', v_auth_a::text, true);
  execute 'set local role authenticated';
  v_format_initial := public.get_format_etiquettes_groupe();
  perform public.enregistrer_format_etiquettes_groupe(40, 60);
  if public.get_format_etiquettes_groupe() is distinct from
      jsonb_build_object('largeur_mm', 40, 'hauteur_mm', 60) then
    raise exception 'Le format du groupe A doit être enregistré';
  end if;
  begin
    perform public.get_format_etiquettes_groupe(v_b);
    raise exception 'Un propriétaire ne doit pas lire un autre groupe';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enregistrer_format_etiquettes_groupe(30, 50, v_b);
    raise exception 'Un propriétaire ne doit pas modifier un autre groupe';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enregistrer_format_etiquettes_groupe(1, 50);
    raise exception 'Une dimension invalide doit être refusée';
  exception when check_violation then null;
  end;

  perform set_config('request.jwt.claim.sub', v_auth_b::text, true);
  if public.get_format_etiquettes_groupe() is distinct from v_format_initial then
    raise exception 'Le format du groupe B ne doit pas changer avec le groupe A';
  end if;
  perform set_config('request.jwt.claim.sub', v_auth_gestionnaire::text, true);
  if (public.get_format_etiquettes_groupe() ->> 'largeur_mm')::numeric <> 40 then
    raise exception 'Le gestionnaire doit lire le format de son groupe';
  end if;
  begin
    perform public.enregistrer_format_etiquettes_groupe(30, 50);
    raise exception 'Le gestionnaire ne doit pas modifier le format';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', v_auth_admin::text, true);
  begin
    perform public.get_format_etiquettes_groupe();
    raise exception 'L’administrateur doit sélectionner explicitement un groupe';
  exception when invalid_parameter_value then null;
  end;
  perform public.enregistrer_format_etiquettes_groupe(32, 52, v_b);
  if public.get_format_etiquettes_groupe(v_b) is distinct from
      jsonb_build_object('largeur_mm', 32, 'hauteur_mm', 52) then
    raise exception 'L’administrateur doit pouvoir gérer un groupe sélectionné';
  end if;
  execute 'reset role';
  update public.employes set actif = false where auth_user_id = v_auth_a;
  perform set_config('request.jwt.claim.sub', v_auth_a::text, true);
  execute 'set local role authenticated';
  begin
    perform public.get_format_etiquettes_groupe();
    raise exception 'Un employé désactivé ne doit pas lire le format';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enregistrer_format_etiquettes_groupe(30, 50);
    raise exception 'Un employé désactivé ne doit pas modifier le format';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  if has_table_privilege('authenticated', 'public.format_etiquettes', 'select')
    or has_table_privilege('authenticated', 'public.formats_etiquettes_groupes', 'select') then
    raise exception 'Les tables de formats ne doivent pas être accessibles directement';
  end if;
  if has_function_privilege('anon', 'public.get_format_etiquettes_groupe(uuid)', 'execute') then
    raise exception 'Les formats ne doivent pas être accessibles anonymement';
  end if;
end
$test$;

rollback;
