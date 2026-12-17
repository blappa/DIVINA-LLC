-- À exécuter avec la migration dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_owner_user uuid;
  v_manager_user uuid;
  v_seller_user uuid;
  v_a_valider uuid;
  v_validee uuid;
begin
  select id, auth_user_id into strict v_owner, v_owner_user
  from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_manager_user
  from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_seller_user
  from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  insert into public.commandes_vente
    (reference, cree_par, client, adresse_livraison, statut, total)
  values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'A_VALIDER', 0)
  returning id into v_a_valider;
  insert into public.commandes_vente
    (reference, cree_par, client, adresse_livraison, statut, total, paiement)
  values ('TEST-' || gen_random_uuid(), v_owner, 'Test', 'Test', 'EN_ATTENTE', 0, 'MOMO')
  returning id into v_validee;

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  perform public.modifier_paiement_commande_a_valider(v_a_valider, 'ESPECES');
  if (select paiement from public.commandes_vente where id = v_a_valider) <> 'ESPECES' then
    raise exception 'Le choix du gestionnaire n’a pas été enregistré';
  end if;
  begin
    perform public.modifier_paiement_commande_a_valider(v_validee, 'ESPECES');
    raise exception 'Modification après validation autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    update public.commandes_vente set paiement = 'ESPECES' where id = v_validee;
    raise exception 'Modification directe après validation autorisée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_paiement_commande_a_valider(v_a_valider, 'INVALIDE');
    raise exception 'Mode de paiement invalide accepté';
  exception when invalid_parameter_value then null;
  end;

  perform set_config('request.jwt.claim.sub', v_seller_user::text, true);
  begin
    perform public.modifier_paiement_commande_a_valider(v_a_valider, 'MOMO');
    raise exception 'Modification par un vendeur autorisée';
  exception when insufficient_privilege then null;
  end;
  if (select paiement from public.commandes_vente where id = v_a_valider) <> 'ESPECES'
    or (select paiement from public.commandes_vente where id = v_validee) <> 'MOMO' then
    raise exception 'Un paiement a été modifié malgré un refus';
  end if;
end
$test$;
