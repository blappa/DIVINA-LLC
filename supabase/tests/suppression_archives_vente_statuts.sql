begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_auth_proprietaire uuid := gen_random_uuid();
  v_auth_vendeur uuid := gen_random_uuid();
  v_auth_autre uuid := gen_random_uuid();
  v_proprietaire uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_autre uuid := gen_random_uuid();
  v_commande uuid;
  v_statut text;
begin
  insert into auth.users(id) values
    (v_auth_proprietaire), (v_auth_vendeur), (v_auth_autre);
  insert into public.groupes(id, label) values (v_groupe, v_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_proprietaire, v_auth_proprietaire, 'Test', 'Proprietaire', 'PROPRIETAIRE', true, v_groupe),
    (v_vendeur, v_auth_vendeur, 'Test', 'Vendeur', 'VENDEUR', true, v_groupe),
    (v_autre, v_auth_autre, 'Test', 'Autre', 'VENDEUR', true, v_groupe);

  for v_statut in select unnest(array['A_VALIDER', 'ANNULEE'])
  loop
    insert into public.commandes_vente(
      id, reference, cree_par, groupe_id, client, adresse_livraison,
      statut, cree_le, archive_le
    ) values (
      gen_random_uuid(), gen_random_uuid()::text, v_vendeur, v_groupe,
      'Test', 'Test', v_statut, now(), now()
    ) returning id into v_commande;
    perform set_config('request.jwt.claim.sub', v_auth_vendeur::text, true);
    perform public.supprimer_commande_vente(v_commande);
    if exists (select 1 from public.commandes_vente where id = v_commande) then
      raise exception 'La commande % doit être supprimée', v_statut;
    end if;
  end loop;

  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, archive_le
  ) values (
    gen_random_uuid(), gen_random_uuid()::text, v_vendeur, v_groupe,
    'Test', 'Test', 'EN_ATTENTE', now() - interval '2 years', now()
  ) returning id into v_commande;
  begin
    perform public.supprimer_commande_vente(v_commande);
    raise exception 'Le vendeur ne doit pas supprimer une commande en attente';
  exception when insufficient_privilege then null;
  end;
  insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
  values (v_commande, v_proprietaire);
  perform set_config('request.jwt.claim.sub', v_auth_proprietaire::text, true);
  perform public.supprimer_commande_vente(v_commande);

  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, archive_le
  ) values (
    gen_random_uuid(), gen_random_uuid()::text, v_vendeur, v_groupe,
    'Test', 'Test', 'EN_ATTENTE', now(), now()
  ) returning id into v_commande;
  begin
    perform public.supprimer_commande_vente(v_commande);
    raise exception 'Le délai doit être conservé pour une commande en attente';
  exception when object_not_in_prerequisite_state then null;
  end;

  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, archive_le
  ) values (
    gen_random_uuid(), gen_random_uuid()::text, v_vendeur, v_groupe,
    'Test', 'Test', 'ANNULEE', now(), now()
  ) returning id into v_commande;
  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  begin
    perform public.supprimer_commande_vente(v_commande);
    raise exception 'Un vendeur non concerné ne doit pas supprimer la commande';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_proprietaire::text, true);
  perform public.supprimer_commande_vente(v_commande);

  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le
  ) values (
    gen_random_uuid(), gen_random_uuid()::text, v_vendeur, v_groupe,
    'Test', 'Test', 'A_VALIDER', now()
  ) returning id into v_commande;
  perform set_config('request.jwt.claim.sub', v_auth_vendeur::text, true);
  begin
    perform public.supprimer_commande_vente(v_commande);
    raise exception 'Le vendeur ne doit pas supprimer une commande active';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.supprimer_commande_vente(v_commande);
    raise exception 'Une suppression anonyme ne doit pas être autorisée';
  exception when insufficient_privilege then null;
  end;
end
$test$;

rollback;
