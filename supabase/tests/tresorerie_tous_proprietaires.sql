begin;

do $prepare$
declare
  v_sans_groupe uuid := gen_random_uuid();
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_soldes text;
begin
  insert into auth.users(id) values
    (v_sans_groupe), (v_groupe_a), (v_groupe_b), (v_vendeur);
  insert into public.groupes(id, label) values
    (v_a, 'TEST-TRESORERIE-A-' || v_a),
    (v_b, 'TEST-TRESORERIE-B-' || v_b);
  insert into public.employes(prenom, nom, role, actif, auth_user_id, groupe_id)
  values
    ('Test', 'Sans groupe', 'PROPRIETAIRE', true, v_sans_groupe, null),
    ('Test', 'Groupe A', 'PROPRIETAIRE', true, v_groupe_a, v_a),
    ('Test', 'Groupe B', 'PROPRIETAIRE', true, v_groupe_b, v_b),
    ('Test', 'Vendeur', 'VENDEUR', true, v_vendeur, v_a);
  select md5(string_agg(c.type || ':' || c.solde, ',' order by c.type))
    into v_soldes from public.tresorerie_comptes c;
  if v_soldes is null then
    raise exception 'Comptes de test absents';
  end if;
  perform set_config('test.tresorerie_sans_groupe', v_sans_groupe::text, true);
  perform set_config('test.tresorerie_groupe_a', v_groupe_a::text, true);
  perform set_config('test.tresorerie_groupe_b', v_groupe_b::text, true);
  perform set_config('test.tresorerie_vendeur', v_vendeur::text, true);
  perform set_config('test.tresorerie_soldes', v_soldes, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_profil text;
  v_soldes text;
begin
  if has_function_privilege('anon', 'public.obtenir_soldes_comptes()', 'execute')
    or not has_function_privilege(
      'authenticated', 'public.obtenir_soldes_comptes()', 'execute'
    ) then
    raise exception 'Autorisations de lecture incorrectes';
  end if;
  foreach v_profil in array array['sans_groupe', 'groupe_a', 'groupe_b'] loop
    perform set_config(
      'request.jwt.claim.sub', current_setting('test.tresorerie_' || v_profil), true
    );
    select md5(string_agg(c.type || ':' || c.solde, ',' order by c.type))
      into v_soldes from public.obtenir_soldes_comptes() c;
    if v_soldes is distinct from current_setting('test.tresorerie_soldes') then
      raise exception 'Soldes incorrects pour %', v_profil;
    end if;
  end loop;

  perform set_config('request.jwt.claim.sub', current_setting('test.tresorerie_vendeur'), true);
  begin
    perform * from public.obtenir_soldes_comptes();
    raise exception 'Un vendeur a accédé aux soldes';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform * from public.obtenir_soldes_comptes();
    raise exception 'Un utilisateur non authentifié a accédé aux soldes';
  exception when insufficient_privilege then null;
  end;
end
$test$;
rollback;
