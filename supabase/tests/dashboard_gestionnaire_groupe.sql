begin;

insert into public.groupes(id, label) values
  ('a0000000-0000-0000-0000-000000000001', 'TEST-DASHBOARD-A'),
  ('b0000000-0000-0000-0000-000000000001', 'TEST-DASHBOARD-B');
insert into auth.users(id) values
  ('a1000000-0000-0000-0000-000000000001'),
  ('b1000000-0000-0000-0000-000000000001'),
  ('c1000000-0000-0000-0000-000000000001'),
  ('d1000000-0000-0000-0000-000000000001');
insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id) values
  ('a2000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'Test', 'Manager A', 'GESTIONNAIRE', true, 'a0000000-0000-0000-0000-000000000001'),
  ('b2000000-0000-0000-0000-000000000001', 'b1000000-0000-0000-0000-000000000001', 'Test', 'Manager B', 'GESTIONNAIRE', true, 'b0000000-0000-0000-0000-000000000001'),
  ('c2000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Test', 'Proprietaire', 'PROPRIETAIRE', true, null),
  ('a3000000-0000-0000-0000-000000000001', null, 'Test', 'Alice', 'VENDEUR', true, 'a0000000-0000-0000-0000-000000000001'),
  ('b3000000-0000-0000-0000-000000000001', null, 'Test', 'Bob', 'VENDEUR', true, 'b0000000-0000-0000-0000-000000000001'),
  ('c3000000-0000-0000-0000-000000000001', null, 'Test', 'Sans groupe', 'VENDEUR', true, null),
  ('d2000000-0000-0000-0000-000000000001', 'd1000000-0000-0000-0000-000000000001', 'Test', 'Ancien manager', 'GESTIONNAIRE', true, 'a0000000-0000-0000-0000-000000000001');

alter table public.employes disable trigger exiger_groupe_gestionnaire;
update public.employes set groupe_id = null
where id = 'd2000000-0000-0000-0000-000000000001';
alter table public.employes enable trigger exiger_groupe_gestionnaire;

do $test_creation$
begin
  if has_function_privilege('anon', 'public.dashboard_gestionnaire_groupe()', 'execute') then
    raise exception 'La fonction est accessible aux utilisateurs anonymes';
  end if;
  begin
    insert into public.employes(prenom, nom, role, actif)
      values ('Test', 'Manager sans groupe', 'GESTIONNAIRE', true);
    raise exception 'Création sans groupe acceptée';
  exception when check_violation then null;
  end;
  begin
    update public.employes set groupe_id = null
      where id = 'a2000000-0000-0000-0000-000000000001';
    raise exception 'Retrait du groupe accepté';
  exception when check_violation then null;
  end;
end
$test_creation$;

insert into public.commandes_vente(id, reference, cree_par, client, adresse_livraison, groupe_id) values
  ('a4000000-0000-0000-0000-000000000001', 'TEST-DASHBOARD-A', 'a3000000-0000-0000-0000-000000000001', 'Test', 'Test', 'a0000000-0000-0000-0000-000000000001'),
  ('b4000000-0000-0000-0000-000000000001', 'TEST-DASHBOARD-B', 'b3000000-0000-0000-0000-000000000001', 'Test', 'Test', 'b0000000-0000-0000-0000-000000000001'),
  ('c4000000-0000-0000-0000-000000000001', 'TEST-DASHBOARD-C', 'c3000000-0000-0000-0000-000000000001', 'Test', 'Test', null);
insert into public.ventes(vendeuse, vendeuse_id, total, commande_vente_id, created_at, annulee_le) values
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 6000, null, now(), null),
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 4000, 'a4000000-0000-0000-0000-000000000001', now(), null),
  ('Bob', 'b3000000-0000-0000-0000-000000000001', 90000, null, now(), null),
  ('Sans groupe', 'c3000000-0000-0000-0000-000000000001', 80000, null, now(), null),
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 70000, 'c4000000-0000-0000-0000-000000000001', now(), null),
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 50000, 'b4000000-0000-0000-0000-000000000001', now(), null),
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 30000, null, now(), now()),
  ('Alice', 'a3000000-0000-0000-0000-000000000001', 20000, null, now() - interval '2 days', null);
insert into public.depenses(montant, cree_par, date_depense, statut_validation) values
  (3000, 'a3000000-0000-0000-0000-000000000001', (now() at time zone 'Africa/Douala')::date, 'VALIDEE'),
  (90000, 'b3000000-0000-0000-0000-000000000001', (now() at time zone 'Africa/Douala')::date, 'VALIDEE'),
  (80000, 'c3000000-0000-0000-0000-000000000001', (now() at time zone 'Africa/Douala')::date, 'VALIDEE'),
  (70000, 'a3000000-0000-0000-0000-000000000001', (now() at time zone 'Africa/Douala')::date, 'EN_ATTENTE_PROPRIETAIRE');

set local role authenticated;
do $test$
declare
  v_data jsonb;
  v_total bigint;
begin
  perform set_config('request.jwt.claim.sub', 'a1000000-0000-0000-0000-000000000001', true);
  v_data := public.dashboard_gestionnaire_groupe();
  select sum((v->>'total')::integer) into v_total from jsonb_array_elements(v_data->'ventes') v;
  if v_total <> 10000 or jsonb_array_length(v_data->'ventes') <> 2 then
    raise exception 'Ventes du groupe incorrectes : %', v_data;
  end if;
  select sum((d->>'montant')::integer) into v_total from jsonb_array_elements(v_data->'depenses') d;
  if v_total <> 3000 or jsonb_array_length(v_data->'depenses') <> 1 then
    raise exception 'Dépenses du groupe incorrectes : %', v_data;
  end if;
  if (select count(*) from public.get_commandes_ventes_jour(now() - interval '1 day', now() + interval '1 day')) <> 1 then
    raise exception 'Les livraisons ne sont pas filtrées par groupe';
  end if;
  perform set_config('request.jwt.claim.sub', 'b1000000-0000-0000-0000-000000000001', true);
  v_data := public.dashboard_gestionnaire_groupe();
  select sum((v->>'total')::integer) into v_total from jsonb_array_elements(v_data->'ventes') v;
  if v_total <> 90000 then
    raise exception 'Ventes du groupe B incorrectes : %', v_data;
  end if;
  perform set_config('request.jwt.claim.sub', 'd1000000-0000-0000-0000-000000000001', true);
  begin
    perform public.dashboard_gestionnaire_groupe();
    raise exception 'Un gestionnaire sans groupe a accédé aux indicateurs';
  exception when insufficient_privilege then null;
  end;
  if (select count(*) from public.get_commandes_ventes_jour(now() - interval '1 day', now() + interval '1 day')) <> 0 then
    raise exception 'Un gestionnaire sans groupe a accédé aux livraisons';
  end if;
  perform set_config('request.jwt.claim.sub', 'c1000000-0000-0000-0000-000000000001', true);
  if (select count(*) from public.get_commandes_ventes_jour(now() - interval '1 day', now() + interval '1 day')) <> 3 then
    raise exception 'La vue propriétaire a été modifiée';
  end if;
  begin
    perform public.dashboard_gestionnaire_groupe();
    raise exception 'Un propriétaire a accédé à la fonction de dashboard gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;
update public.employes set groupe_id = 'b0000000-0000-0000-0000-000000000001'
where id = 'a3000000-0000-0000-0000-000000000001';
set local role authenticated;
do $test_groupe_origine$
declare
  v_data jsonb;
  v_total bigint;
begin
  perform set_config('request.jwt.claim.sub', 'a1000000-0000-0000-0000-000000000001', true);
  v_data := public.dashboard_gestionnaire_groupe();
  select sum((v->>'total')::integer) into v_total from jsonb_array_elements(v_data->'ventes') v;
  if v_total <> 10000 then
    raise exception 'Le changement de groupe a déplacé les ventes : %', v_data;
  end if;
  select sum((d->>'montant')::integer) into v_total from jsonb_array_elements(v_data->'depenses') d;
  if v_total <> 3000 then
    raise exception 'Le changement de groupe a déplacé les dépenses : %', v_data;
  end if;
  perform set_config('request.jwt.claim.sub', 'b1000000-0000-0000-0000-000000000001', true);
  v_data := public.dashboard_gestionnaire_groupe();
  select sum((v->>'total')::integer) into v_total from jsonb_array_elements(v_data->'ventes') v;
  if v_total <> 90000 then
    raise exception 'Le nouveau groupe a récupéré les anciennes ventes : %', v_data;
  end if;
end
$test_groupe_origine$;
rollback;
