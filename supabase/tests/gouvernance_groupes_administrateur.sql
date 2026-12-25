begin;

do $test$
declare
  v_admin uuid := gen_random_uuid();
  v_admin_inactif uuid := gen_random_uuid();
  v_proprietaire uuid := gen_random_uuid();
  v_gestionnaire uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_livreur uuid := gen_random_uuid();
  v_autre uuid;
  v_groupe uuid;
  v_label text := 'Gouvernance ' || gen_random_uuid()::text;
begin
  insert into auth.users(id) values
    (v_admin), (v_admin_inactif), (v_proprietaire),
    (v_gestionnaire), (v_vendeur), (v_livreur);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif)
  values
    (gen_random_uuid(), v_admin, 'Test', 'Administrateur', 'ADMINISTRATEUR', true),
    (gen_random_uuid(), v_admin_inactif, 'Test', 'Admin inactif', 'ADMINISTRATEUR', false),
    (gen_random_uuid(), v_proprietaire, 'Test', 'Proprietaire', 'PROPRIETAIRE', true),
    (gen_random_uuid(), v_gestionnaire, 'Test', 'Gestionnaire', 'GESTIONNAIRE', true),
    (gen_random_uuid(), v_vendeur, 'Test', 'Vendeur', 'VENDEUR', true),
    (gen_random_uuid(), v_livreur, 'Test', 'Livreur', 'LIVREUR', true);

  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  execute 'set local role authenticated';
  v_groupe := public.creer_groupe(v_label, 'Description initiale');
  if not exists (select 1 from public.groupes where id = v_groupe and actif) then
    raise exception 'L’administrateur doit voir le nouveau groupe actif';
  end if;
  perform public.modifier_groupe(v_groupe, v_label || ' modifié', 'Nouvelle description');
  perform public.modifier_groupe(v_groupe, v_label || ' modifié', 'Nouvelle description');
  begin
    perform public.supprimer_groupe(v_groupe);
    raise exception 'La suppression physique doit rester interdite';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.modifier_groupe(v_groupe, 'Modification annulée', null);
    raise exception 'Annulation test';
  exception when raise_exception then null;
  end;

  foreach v_autre in array array[
    v_admin_inactif, v_proprietaire, v_gestionnaire, v_vendeur, v_livreur
  ] loop
    perform set_config('request.jwt.claim.sub', v_autre::text, true);
    begin
      perform public.creer_groupe('Interdit', null);
      raise exception 'La création est réservée à l’administrateur actif';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.modifier_groupe(v_groupe, 'Interdit', null);
      raise exception 'La modification est réservée à l’administrateur actif';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.supprimer_groupe(v_groupe);
      raise exception 'La suppression est réservée à l’administrateur actif';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.creer_groupe('Interdit', null);
    raise exception 'La création anonyme doit être refusée';
  exception when insufficient_privilege then null;
  end;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  update public.groupes set actif = false where id = v_groupe;
  update public.groupes set actif = true where id = v_groupe;
  if (select count(*) from app_private.journal_audit_global
      where objet_id = v_groupe and acteur_auth_id = v_admin) <> 4
    or not exists (
      select 1 from app_private.journal_audit_global
      where objet_id = v_groupe and action = 'GROUPE_MODIFIE'
        and avant ->> 'label' = v_label and apres ->> 'label' = v_label || ' modifié'
    )
    or not exists (
      select 1 from app_private.journal_audit_global
      where objet_id = v_groupe and action = 'GROUPE_DESACTIVE'
        and (avant ->> 'actif')::boolean and not (apres ->> 'actif')::boolean
    )
    or not exists (
      select 1 from app_private.journal_audit_global
      where objet_id = v_groupe and action = 'GROUPE_REACTIVE'
        and not (avant ->> 'actif')::boolean and (apres ->> 'actif')::boolean
    ) then
    raise exception 'Les événements de groupe doivent être exacts et transactionnels';
  end if;
  if not exists (select 1 from public.groupes where id = v_groupe and actif) then
    raise exception 'Le groupe et son historique doivent être conservés';
  end if;
end
$test$;

rollback;
