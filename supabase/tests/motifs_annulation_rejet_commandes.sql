-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner public.employes%rowtype;
  v_manager public.employes%rowtype;
  v_rejet uuid;
  v_annulation uuid;
  v_offre uuid;
  v_retrait uuid;
  v_attente uuid;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select * into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner.auth_user_id::text, true);
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (
    'TEST-' || gen_random_uuid()::text, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 0, 0
  ) returning id into v_rejet;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (
    'TEST-' || gen_random_uuid()::text, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 0, 0
  ) returning id into v_annulation;
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_annulation;
  update public.livraisons_commandes_vente set statut = 'EXPIREE' where commande_id = v_annulation;
  if not found then raise exception 'Livraison test absente'; end if;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values
    ('TEST-' || gen_random_uuid()::text, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 0, 0)
  returning id into v_offre;
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_offre;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values
    ('TEST-' || gen_random_uuid()::text, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 0, 0)
  returning id into v_retrait;
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_retrait;
  update public.livraisons_commandes_vente
  set statut = 'EN_COURS', livreur_id = v_manager.id, acceptee_le = now()
  where commande_id = v_retrait;
  update public.livraisons_commandes_vente
  set retrait_confirme_le = now() where commande_id = v_retrait;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values
    ('TEST-' || gen_random_uuid()::text, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 0, 0)
  returning id into v_attente;
  perform set_config('test.owner_user', v_owner.auth_user_id::text, true);
  perform set_config('test.manager_user', v_manager.auth_user_id::text, true);
  perform set_config('test.rejet', v_rejet::text, true);
  perform set_config('test.annulation', v_annulation::text, true);
  perform set_config('test.offre', v_offre::text, true);
  perform set_config('test.retrait', v_retrait::text, true);
  perform set_config('test.attente', v_attente::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_rejet uuid := current_setting('test.rejet')::uuid;
  v_annulation uuid := current_setting('test.annulation')::uuid;
  v_offre uuid := current_setting('test.offre')::uuid;
  v_retrait uuid := current_setting('test.retrait')::uuid;
  v_attente uuid := current_setting('test.attente')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if public.get_livraison_commande_vente(v_retrait)->>'retrait_confirme_le' is null then
    raise exception 'Le retrait confirmé est absent du détail';
  end if;
  begin
    perform public.rejeter_commande_vente_a_valider(v_rejet, 'Motif');
    raise exception 'Rejet autorise au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.annuler_commande_avec_motif(v_annulation, '  ');
    raise exception 'Annulation sans motif acceptee';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.annuler_commande_vente_non_livree(v_annulation);
    raise exception 'Ancienne annulation sans motif autorisee';
  exception when insufficient_privilege then null;
  end;
  perform public.annuler_commande_avec_motif(v_annulation, 'Client absent');
  if not exists (
    select 1 from public.commandes_vente_modifications
    where commande_id = v_annulation and action = 'ANNULATION' and motif = 'Client absent'
  ) then raise exception 'Historique annulation absent'; end if;
  perform public.annuler_commande_avec_motif(v_offre, 'Client absent');
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_offre and statut = 'NON_LIVREE'
  ) then raise exception 'Offre de livraison encore active'; end if;
  begin
    perform public.accepter_livraison_commande_vente(v_offre);
    raise exception 'Offre annulée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.annuler_commande_avec_motif(v_retrait, 'Client absent');
    raise exception 'Annulation après retrait autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.annuler_commande_avec_motif(v_attente, 'Erreur de saisie');
  if not exists (
    select 1 from public.commandes_vente where id = v_attente and statut = 'ANNULEE'
  ) then raise exception 'Commande à valider non annulée'; end if;
  begin
    perform public.annuler_commande_avec_motif(v_offre, 'Deuxième demande');
    raise exception 'Double annulation autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  begin
    perform public.rejeter_commande_vente_a_valider(v_rejet, ' ');
    raise exception 'Rejet sans motif accepte';
  exception when invalid_parameter_value then null;
  end;
  perform public.rejeter_commande_vente_a_valider(v_rejet, 'Articles indisponibles');
  if not exists (
    select 1 from public.commandes_vente
    where id = v_rejet and statut = 'REJETEE' and motif_rejet = 'Articles indisponibles'
  ) then raise exception 'Rejet incorrect'; end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if not exists (
    select 1 from public.commandes_vente_modifications
    where commande_id = v_rejet and action = 'REJET' and motif = 'Articles indisponibles'
  ) then raise exception 'Historique rejet absent pour le createur'; end if;
end
$test$;
reset role;
