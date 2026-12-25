begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_auth_createur uuid := gen_random_uuid();
  v_auth_autre uuid := gen_random_uuid();
  v_createur uuid := gen_random_uuid();
  v_autre uuid := gen_random_uuid();
  v_createur_b uuid := gen_random_uuid();
  v_commande uuid := gen_random_uuid();
  v_commande_b uuid := gen_random_uuid();
  v_nombre integer;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  insert into auth.users(id) values (v_auth_createur), (v_auth_autre);
  insert into public.groupes(id, label) values
    (v_groupe, v_groupe::text), (v_groupe_b, v_groupe_b::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_createur, v_auth_createur, 'Test', 'Createur', 'VENDEUR', true, v_groupe),
    (v_autre, v_auth_autre, 'Test', 'Autre', 'GESTIONNAIRE', true, v_groupe),
    (v_createur_b, null, 'Test', 'B', 'VENDEUR', true, v_groupe_b);
  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, archive_restauree_le
  ) values (v_commande_b, v_commande_b::text, v_createur_b, null, 'Test', 'Test',
    'A_VALIDER', now() - interval '2 years', now());
  insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
  values (v_commande_b, v_createur) on conflict do nothing;
  perform set_config('request.jwt.claim.sub', v_auth_createur::text, true);
  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le
  ) values (v_commande, v_commande::text, v_createur, v_groupe, 'Test', 'Test',
    'A_VALIDER', now());

  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  begin
    perform public.archiver_commande_vente(v_commande);
    raise exception 'Un non-intervenant ne doit pas archiver la commande';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_createur::text, true);
  perform public.archiver_commande_vente(v_commande);

  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  execute 'set local role authenticated';
  select count(*) into v_nombre from public.commandes_vente where id = v_commande;
  execute 'reset role';
  if v_nombre <> 0 then
    raise exception 'Une archive ne doit pas être visible par un non-intervenant';
  end if;
  begin
    perform public.restaurer_commande_vente(v_commande);
    raise exception 'Un non-intervenant ne doit pas restaurer une archive';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_createur::text, true);
  execute 'set local role authenticated';
  select count(*) into v_nombre from public.commandes_vente where id = v_commande;
  execute 'reset role';
  if v_nombre <> 1 then
    raise exception 'Le créateur doit voir son archive';
  end if;
  perform public.restaurer_commande_vente(v_commande);

  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  update public.commandes_vente set client = 'Modifié' where id = v_commande;
  perform public.archiver_commande_vente(v_commande);
  execute 'set local role authenticated';
  select count(*) into v_nombre from public.commandes_vente where id = v_commande;
  execute 'reset role';
  if v_nombre <> 1 then
    raise exception 'Un intervenant ultérieur doit voir son archive';
  end if;

  perform set_config('request.jwt.claim.sub', v_auth_createur::text, true);
  begin
    perform public.archiver_commande_vente(v_commande_b);
    raise exception 'Une commande historique d’un autre groupe ne doit pas être archivée';
  exception when no_data_found then null;
  end;
  begin
    perform public.supprimer_commande_vente(v_commande_b);
    raise exception 'Une commande historique d’un autre groupe ne doit pas être supprimée';
  exception when object_not_in_prerequisite_state then null;
  end;
  update public.commandes_vente set archive_le = now() where id = v_commande_b;
  begin
    perform public.restaurer_commande_vente(v_commande_b);
    raise exception 'Une archive historique d’un autre groupe ne doit pas être restaurée';
  exception when no_data_found then null;
  end;
  begin
    perform public.supprimer_commande_vente(v_commande_b);
    raise exception 'Une archive historique d’un autre groupe ne doit pas être supprimée';
  exception when object_not_in_prerequisite_state then null;
  end;
  assert exists (select 1 from public.commandes_vente where id = v_commande_b);
end
$test$;

rollback;
