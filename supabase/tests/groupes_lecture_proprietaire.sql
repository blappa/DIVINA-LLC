-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_role text;
  v_auth uuid;
  v_groupe uuid := gen_random_uuid();
begin
  foreach v_role in array array['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'] loop
    select e.auth_user_id into v_auth
    from public.employes e
    where e.role = v_role and e.actif and e.auth_user_id is not null
    limit 1;
    if v_auth is null then
      raise exception 'Profil de test indisponible : %', v_role;
    end if;
    perform set_config('test.groupe_auth_' || lower(v_role), v_auth::text, true);
  end loop;
  insert into public.groupes(id, label)
  values (v_groupe, 'TEST-PRIVE-' || v_groupe::text);
  perform set_config('test.groupe_prive', v_groupe::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_role text;
  v_visible boolean;
begin
  foreach v_role in array array['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'] loop
    perform set_config(
      'request.jwt.claim.sub',
      current_setting('test.groupe_auth_' || lower(v_role)),
      true
    );
    select exists (
      select 1 from public.groupes
      where id = current_setting('test.groupe_prive')::uuid
    ) into v_visible;
    if v_visible is distinct from (v_role = 'PROPRIETAIRE') then
      raise exception 'Visibilité des groupes incorrecte pour %', v_role;
    end if;
  end loop;
end
$test$;
reset role;
