begin;

do $test$
declare
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_inactif uuid := gen_random_uuid();
  v_auth_admin uuid := gen_random_uuid();
  v_auth_proprietaire uuid := gen_random_uuid();
  v_cle uuid := gen_random_uuid();
  v_id uuid;
  v_etat jsonb;
  v_ca jsonb;
  v_especes_avant bigint;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
begin
  insert into auth.users(id) values (v_auth_admin), (v_auth_proprietaire);
  insert into public.groupes(id, label) values (v_a, v_a::text), (v_b, v_b::text);
  insert into public.groupes(id, label, actif) values (v_inactif, v_inactif::text, false);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (gen_random_uuid(), v_auth_admin, 'Test', 'Admin', 'ADMINISTRATEUR', true, null),
    (gen_random_uuid(), v_auth_proprietaire, 'Test', 'Proprio', 'PROPRIETAIRE', true, v_a);
  select solde into v_especes_avant from public.tresorerie_comptes where type = 'ESPECE';

  perform set_config('request.jwt.claim.sub', v_auth_proprietaire::text, true);
  begin
    perform public.tresorerie_administrateur_groupe(v_a);
    raise exception 'Le propriétaire ne doit pas lire la trésorerie administrateur';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enregistrer_mouvement_administrateur_groupe(
      v_a, gen_random_uuid(), 'VERSEMENT', 10, null, 'ESPECE', 'x');
    raise exception 'Le propriétaire ne doit pas utiliser la fonction administrateur';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', v_auth_admin::text, true);
  v_id := public.enregistrer_mouvement_administrateur_groupe(
    v_a, v_cle, 'VERSEMENT', 5000, null, 'ESPECE', 'Dépôt test');
  if public.enregistrer_mouvement_administrateur_groupe(
    v_a, v_cle, 'VERSEMENT', 5000, null, 'ESPECE', 'Dépôt test') <> v_id then
    raise exception 'La reprise doit renvoyer le même mouvement';
  end if;
  begin
    perform public.enregistrer_mouvement_administrateur_groupe(
      v_b, v_cle, 'VERSEMENT', 5000, null, 'ESPECE', 'Dépôt test');
    raise exception 'La même clé ne doit pas viser un autre groupe';
  exception when invalid_parameter_value then null;
  end;
  perform public.enregistrer_mouvement_administrateur_groupe(
    v_a, gen_random_uuid(), 'TRANSFERT', 2000, 'ESPECE', 'MOMO', 'Transfert');
  perform public.enregistrer_mouvement_administrateur_groupe(
    v_b, gen_random_uuid(), 'RETRAIT', 700, 'MOMO', null, 'Retrait B');
  begin
    perform public.enregistrer_mouvement_administrateur_groupe(
      v_inactif, gen_random_uuid(), 'VERSEMENT', 1, null, 'MOMO', 'x');
    raise exception 'Un groupe désactivé doit refuser les nouvelles opérations';
  exception when object_not_in_prerequisite_state then null;
  end;

  v_etat := public.tresorerie_administrateur_groupe(v_a);
  if (v_etat #>> '{soldes,ESPECE}')::bigint <> 3000
    or (v_etat #>> '{soldes,MOMO}')::bigint <> 2000
    or jsonb_array_length(v_etat -> 'mouvements') <> 2
    or v_etat::text like '%Retrait B%' then
    raise exception 'La trésorerie du groupe A est incorrecte : %', v_etat;
  end if;
  v_etat := public.tresorerie_administrateur_groupe(v_b);
  if (v_etat #>> '{soldes,MOMO}')::bigint <> -700
    or jsonb_array_length(v_etat -> 'mouvements') <> 1 then
    raise exception 'La trésorerie du groupe B doit rester isolée : %', v_etat;
  end if;
  if (select solde from public.tresorerie_comptes where type = 'ESPECE')
    <> v_especes_avant + 3000 then
    raise exception 'Le solde global doit suivre les mouvements';
  end if;

  v_ca := public.dashboard_ca_administrateur_groupe(v_a, v_jour);
  if (v_ca ->> 'ca_annee')::bigint <> 0
    or (v_ca ->> 'ca_mois')::bigint <> 0
    or (v_ca ->> 'ca_semaine')::bigint <> 0
    or jsonb_array_length(v_ca -> 'jours') <> 0 then
    raise exception 'Le dépôt manuel du groupe A ne doit pas affecter le CA : %', v_ca;
  end if;
  v_ca := public.dashboard_ca_administrateur_groupe(v_b, v_jour);
  if (v_ca ->> 'ca_annee')::bigint <> 0
    or (v_ca ->> 'ca_mois')::bigint <> 0
    or (v_ca ->> 'ca_semaine')::bigint <> 0
    or jsonb_array_length(v_ca -> 'jours') <> 0 then
    raise exception 'Le retrait manuel du groupe B ne doit pas affecter le CA : %', v_ca;
  end if;
end
$test$;

rollback;
