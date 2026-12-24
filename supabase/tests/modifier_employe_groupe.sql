begin;

insert into public.groupes(id, label) values
  ('a0000000-0000-0000-0000-000000000001', 'TEST-EDITION-A'),
  ('b0000000-0000-0000-0000-000000000001', 'TEST-EDITION-B');
insert into auth.users(id) values
  ('c1000000-0000-0000-0000-000000000001'),
  ('d1000000-0000-0000-0000-000000000001'),
  ('e1000000-0000-0000-0000-000000000001');
insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id, date_entree) values
  ('c2000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Test', 'Proprietaire', 'PROPRIETAIRE', true, null, '2026-01-01'),
  ('d2000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000001', 'Test', 'Proprietaire groupe', 'PROPRIETAIRE', true, 'a0000000-0000-0000-0000-000000000001', '2026-01-01'),
  ('e2000000-0000-0000-0000-000000000001', 'e1000000-0000-0000-0000-000000000001', 'Test', 'Vendeur', 'VENDEUR', true, 'a0000000-0000-0000-0000-000000000001', '2026-01-01');

do $droits$
begin
  if has_function_privilege('anon', 'public.modifier_employe_et_groupe(uuid,text,text,text,boolean,date,uuid)', 'execute') then
    raise exception 'La modification est accessible aux utilisateurs anonymes';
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
    raise exception 'Le rôle et le groupe ne sont pas enregistrés ensemble';
  end if;

  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
      'ROLE_INVALIDE', true, '2026-01-01', 'a0000000-0000-0000-0000-000000000001'
    );
    raise exception 'Le rôle invalide a été accepté';
  exception when check_violation then null;
  end;
  select role, groupe_id into v_role, v_groupe from public.employes
    where id = 'e2000000-0000-0000-0000-000000000001';
  if v_role <> 'GESTIONNAIRE' or v_groupe <> 'b0000000-0000-0000-0000-000000000001' then
    raise exception 'La modification échouée a conservé un changement partiel';
  end if;

  perform public.modifier_employe_et_groupe(
    'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
    'VENDEUR', true, '2026-01-01', null
  );
  select role, groupe_id into v_role, v_groupe from public.employes
    where id = 'e2000000-0000-0000-0000-000000000001';
  if v_role <> 'VENDEUR' or v_groupe is not null then
    raise exception 'Le changement de rôle et la suppression du groupe ont échoué';
  end if;

  perform set_config('request.jwt.claim.sub', 'd1000000-0000-0000-0000-000000000001', true);
  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
      'GESTIONNAIRE', true, '2026-01-01', 'a0000000-0000-0000-0000-000000000001'
    );
    raise exception 'Le propriétaire de groupe a modifié un autre groupe';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', 'e1000000-0000-0000-0000-000000000001', true);
  begin
    perform public.modifier_employe_et_groupe(
      'e2000000-0000-0000-0000-000000000001', 'Test', 'Vendeur',
      'VENDEUR', true, '2026-01-01', null
    );
    raise exception 'Un vendeur a modifié un employé';
  exception when insufficient_privilege then null;
  end;
end
$tests$;
rollback;
