-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_role text;
  v_auth uuid;
begin
  foreach v_role in array array['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'] loop
    select e.auth_user_id into v_auth
    from public.employes e
    where e.role = v_role and e.actif and e.auth_user_id is not null
    limit 1;
    if v_auth is null then raise exception 'Profil indisponible : %', v_role; end if;
    perform set_config('test.employe_auth_' || lower(v_role), v_auth::text, true);
  end loop;
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_role text;
  v_refuse boolean;
begin
  foreach v_role in array array['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'] loop
    perform set_config(
      'request.jwt.claim.sub',
      current_setting('test.employe_auth_' || lower(v_role)),
      true
    );
    perform e.id, e.prenom, e.nom, e.email, e.role, e.actif, e.date_entree
    from public.employes e
    where e.auth_user_id = auth.uid();
    if not found then raise exception 'Lecture du profil échouée pour %', v_role; end if;
    v_refuse := false;
    begin
      perform e.groupe_id from public.employes e limit 1;
    exception when insufficient_privilege then
      v_refuse := true;
    end;
    if not v_refuse then raise exception 'Colonne groupe visible pour %', v_role; end if;
    if v_role <> 'PROPRIETAIRE'
      and exists (select 1 from public.obtenir_groupes_entites('employes')) then
      raise exception 'RPC de groupes visible pour %', v_role;
    end if;
  end loop;
end
$test$;
reset role;
