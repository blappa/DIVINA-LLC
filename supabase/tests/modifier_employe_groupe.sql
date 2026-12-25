begin;

insert into public.groupes(id, label) values
  ('a0000000-0000-0000-0000-000000000001', 'TEST-EDITION-A'),
  ('b0000000-0000-0000-0000-000000000001', 'TEST-EDITION-B');
insert into auth.users(id) values
  ('c1000000-0000-0000-0000-000000000001'),
  ('d1000000-0000-0000-0000-000000000001'),
  ('e1000000-0000-0000-0000-000000000001'),
  ('f1000000-0000-0000-0000-000000000001'),
  ('a1000000-0000-0000-0000-000000000001');
insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id, date_entree) values
  ('c2000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Test', 'Admin', 'ADMINISTRATEUR', true, null, '2026-01-01'),
  ('d2000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000001', 'Test', 'Proprietaire A', 'PROPRIETAIRE', true, 'a0000000-0000-0000-0000-000000000001', '2026-01-01'),
  ('e2000000-0000-0000-0000-000000000001', 'e1000000-0000-0000-0000-000000000001', 'Test', 'Vendeur', 'VENDEUR', true, 'a0000000-0000-0000-0000-000000000001', '2026-01-01'),
  ('f2000000-0000-0000-0000-000000000001', 'f1000000-0000-0000-0000-000000000001', 'Test', 'Proprietaire B', 'PROPRIETAIRE', true, 'b0000000-0000-0000-0000-000000000001', '2026-01-01'),
  ('a2000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'Test', 'Admin inactif', 'ADMINISTRATEUR', false, null, '2026-01-01');

create function pg_temp.modifier_role_sans_rls(p_id uuid, p_role text)
returns void language sql security definer set search_path = ''
as $function$
  update public.employes set role = p_role where id = p_id
$function$;
create function pg_temp.modifier_acces_sans_rls(p_id uuid, p_actif boolean)
returns void language sql security definer set search_path = ''
as $function$
  update public.employes set actif = p_actif where id = p_id
$function$;
create function pg_temp.modifier_auth_sans_rls(p_id uuid, p_auth uuid)
returns void language sql security definer set search_path = ''
as $function$
  update public.employes set auth_user_id = p_auth where id = p_id
$function$;
create function pg_temp.creer_profil_sans_rls(p_groupe uuid)
returns void language sql security definer set search_path = ''
as $function$
  insert into public.employes(id, prenom, nom, role, actif, groupe_id, date_entree)
  values (gen_random_uuid(), 'Test', 'Non autorisé', 'VENDEUR', true, p_groupe, '2026-01-01')
$function$;

do $droits$
begin
  if has_function_privilege('anon', 'public.modifier_employe_et_groupe(uuid,text,text,text,boolean,date,uuid)', 'execute')
    or has_function_privilege('anon', 'public.definir_groupe_employe(uuid,uuid)', 'execute') then
    raise exception 'La gestion des employés est accessible aux utilisateurs anonymes';
  end if;
end
$droits$;

set local role authenticated;
do $tests$
declare
  v_role text;
  v_groupe uuid;
begin
  perform set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', true);
  perform public.modifier_employe_et_groupe(
    'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
    'GESTIONNAIRE', true, '2026-01-01', 'b0000000-0000-0000-0000-000000000001'
  );
  select role, groupe_id into v_role, v_groupe from public.employes
  where id = 'e2000000-0000-0000-0000-000000000001';
  if v_role <> 'GESTIONNAIRE' or v_groupe <> 'b0000000-0000-0000-0000-000000000001' then
    raise exception 'Le rôle et le groupe doivent être enregistrés ensemble';
  end if;
  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
      'ROLE_INVALIDE', true, '2026-01-01', 'a0000000-0000-0000-0000-000000000001'
    );
    raise exception 'Le rôle invalide doit être refusé';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
      'VENDEUR', true, '2026-01-01', null
    );
    raise exception 'Un vendeur sans groupe doit être refusé';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Changé', 'Vendeur',
      'VENDEUR', true, '2026-01-01', 'b0000000-0000-0000-0000-000000000099'
    );
    raise exception 'Un groupe inexistant doit être refusé';
  exception when foreign_key_violation then null;
  end;
  if not exists (
    select 1 from public.employes
    where id = 'e2000000-0000-0000-0000-000000000001'
      and prenom = 'Test' and role = 'GESTIONNAIRE'
      and groupe_id = 'b0000000-0000-0000-0000-000000000001'
  ) then
    raise exception 'Une modification refusée ne doit rien enregistrer';
  end if;
  perform public.definir_groupe_employe(
    'e2000000-0000-0000-0000-000000000001',
    'a0000000-0000-0000-0000-000000000001'
  );
  begin
    perform public.definir_groupe_employe(
      'c2000000-0000-0000-0000-000000000001',
      'a0000000-0000-0000-0000-000000000001'
    );
    raise exception 'Un administrateur doit rester sans groupe';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub', 'd1000000-0000-0000-0000-000000000001', true);
  update public.employes set
    prenom = 'Test', nom = 'Vendeur', role = 'GESTIONNAIRE',
    actif = false, date_entree = '2026-01-01'
  where id = 'e2000000-0000-0000-0000-000000000001';
  if not found then
    raise exception 'Le propriétaire doit pouvoir bloquer son employé';
  end if;
  update public.employes set actif = true
  where id = 'e2000000-0000-0000-0000-000000000001';
  begin
    perform pg_temp.modifier_role_sans_rls(
      'e2000000-0000-0000-0000-000000000001', 'ADMINISTRATEUR'
    );
    raise exception 'Le propriétaire ne doit pas promouvoir un employé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform pg_temp.creer_profil_sans_rls('a0000000-0000-0000-0000-000000000001');
    raise exception 'Le propriétaire ne doit pas créer un profil';
  exception when insufficient_privilege then null;
  end;
  begin
    perform pg_temp.modifier_auth_sans_rls(
      'e2000000-0000-0000-0000-000000000001',
      'd1000000-0000-0000-0000-000000000001'
    );
    raise exception 'Le propriétaire ne doit pas modifier une identité Auth';
  exception when insufficient_privilege then null;
  end;
  begin
    perform pg_temp.modifier_acces_sans_rls(
      'f2000000-0000-0000-0000-000000000001', false
    );
    raise exception 'Le propriétaire ne doit pas bloquer un autre propriétaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.definir_groupe_employe(
      'e2000000-0000-0000-0000-000000000001',
      'b0000000-0000-0000-0000-000000000001'
    );
    raise exception 'Le transfert doit être réservé à l’administrateur';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', 'f1000000-0000-0000-0000-000000000001', true);
  begin
    perform pg_temp.modifier_acces_sans_rls(
      'e2000000-0000-0000-0000-000000000001', false
    );
    raise exception 'Un propriétaire ne doit pas bloquer un autre groupe';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', 'a1000000-0000-0000-0000-000000000001', true);
  begin
    perform pg_temp.modifier_role_sans_rls(
      'e2000000-0000-0000-0000-000000000001', 'VENDEUR'
    );
    raise exception 'Un administrateur inactif ne doit rien modifier';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', 'e1000000-0000-0000-0000-000000000001', true);
  begin
    perform pg_temp.modifier_role_sans_rls(
      'e2000000-0000-0000-0000-000000000001', 'ADMINISTRATEUR'
    );
    raise exception 'Un employé ne doit pas se promouvoir';
  exception when insufficient_privilege then null;
  end;
end
$tests$;

reset role;
do $service$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end
$service$;
grant usage on schema public to service_role;
grant insert, select on public.employes to service_role;
set local role service_role;
select set_config('request.jwt.claim.sub', '', true);
insert into public.employes(id, prenom, nom, role, actif, groupe_id, date_entree)
values (
  'b2000000-0000-0000-0000-000000000001', 'Test', 'Invitation',
  'VENDEUR', true, 'a0000000-0000-0000-0000-000000000001', '2026-01-01'
);
do $service$
begin
  begin
    insert into public.employes(id, prenom, nom, role, actif, groupe_id, date_entree)
    values (
      gen_random_uuid(), 'Test', 'Admin avec groupe', 'ADMINISTRATEUR', true,
      'a0000000-0000-0000-0000-000000000001', '2026-01-01'
    );
    raise exception 'Un administrateur ne doit jamais appartenir à un groupe';
  exception when check_violation then null;
  end;
end
$service$;

rollback;
