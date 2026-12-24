begin;

insert into public.employes(id, auth_user_id, role, actif, groupe_id) values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000201', 'PROPRIETAIRE', true, null),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000202', 'VENDEUR', true, '00000000-0000-0000-0000-000000000301'),
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-000000000203', 'GESTIONNAIRE', true, '00000000-0000-0000-0000-000000000302'),
  ('00000000-0000-0000-0000-000000000104', '00000000-0000-0000-0000-000000000204', 'VENDEUR', true, '00000000-0000-0000-0000-000000000301');
insert into public.commandes_vente(id, cree_par, groupe_id, reference, cree_le, archive_le, client) values
  ('00000000-0000-0000-0000-000000000401', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000301', 'ARCHIVE-MANUEL', now(), now(), 'Original'),
  ('00000000-0000-0000-0000-000000000402', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000301', 'ARCHIVE-AUTO', now() - interval '2 months', null, 'Original'),
  ('00000000-0000-0000-0000-000000000403', '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000301', 'ACTIVE', now(), null, 'Original');
-- Les lignes sont créées avant l'archivage pour représenter des commandes existantes.
alter table public.commandes_vente_lignes disable trigger verrouiller_lignes_commande_vente_archivee;
alter table public.livraisons_commandes_vente disable trigger verrouiller_livraison_commande_vente_archivee;
insert into public.commandes_vente_lignes(id, commande_id, quantite) values
  ('00000000-0000-0000-0000-000000000501', '00000000-0000-0000-0000-000000000401', 1),
  ('00000000-0000-0000-0000-000000000502', '00000000-0000-0000-0000-000000000402', 1);
insert into public.livraisons_commandes_vente(commande_id, statut, accepter_avant) values
  ('00000000-0000-0000-0000-000000000401', 'A_ACCEPTER', now() - interval '1 day'),
  ('00000000-0000-0000-0000-000000000403', 'A_ACCEPTER', now() - interval '1 day');
alter table public.commandes_vente_lignes enable trigger verrouiller_lignes_commande_vente_archivee;
alter table public.livraisons_commandes_vente enable trigger verrouiller_livraison_commande_vente_archivee;

do $test$
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000201', true);
  begin
    update public.commandes_vente set client='Modification'
    where id='00000000-0000-0000-0000-000000000401';
    raise exception 'Modification de commande archivée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    update public.commandes_vente_lignes set quantite=2
    where id='00000000-0000-0000-0000-000000000502';
    raise exception 'Modification de ligne archivée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into public.scans_retrait_livraison values
      ('00000000-0000-0000-0000-000000000501', 1);
    raise exception 'Scan de commande archivée accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into app_private.demandes_contact_commande_vente(commande_id) values
      ('00000000-0000-0000-0000-000000000401');
    raise exception 'Contact de commande archivée accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into storage.objects(bucket_id, name) values
      ('preuves-paiement-commandes', '00000000-0000-0000-0000-000000000401/preuve');
    raise exception 'Document de commande archivée accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  insert into storage.objects(bucket_id, name) values
    ('autre-bucket', '00000000-0000-0000-0000-000000000401/preuve');
  perform public.expirer_livraisons_commandes();
  if (select statut from public.livraisons_commandes_vente
      where commande_id='00000000-0000-0000-0000-000000000401') <> 'A_ACCEPTER' then
    raise exception 'Une livraison archivée a expiré';
  end if;
  if (select statut from public.livraisons_commandes_vente
      where commande_id='00000000-0000-0000-0000-000000000403') <> 'EXPIREE' then
    raise exception 'Une livraison active échue n’a pas expiré';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000203', true);
  begin
    perform public.restaurer_commande_vente('00000000-0000-0000-0000-000000000401');
    raise exception 'Restauration hors groupe acceptée';
  exception when no_data_found then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000204', true);
  begin
    perform public.restaurer_commande_vente('00000000-0000-0000-0000-000000000401');
    raise exception 'Restauration par un vendeur non assigné acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.restaurer_commande_vente('00000000-0000-0000-0000-000000000401');
    raise exception 'Restauration anonyme acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000202', true);
  perform public.restaurer_commande_vente('00000000-0000-0000-0000-000000000402');
  update public.commandes_vente set client='Restaurée'
  where id='00000000-0000-0000-0000-000000000402';
  update public.commandes_vente_lignes set quantite=2
  where id='00000000-0000-0000-0000-000000000502';
  insert into app_private.demandes_contact_commande_vente(commande_id) values
    ('00000000-0000-0000-0000-000000000402');
  insert into storage.objects(bucket_id, name) values
    ('preuves-paiement-commandes', '00000000-0000-0000-0000-000000000402/preuve');
  delete from public.commandes_vente
  where id='00000000-0000-0000-0000-000000000401';
  if exists (select 1 from public.commandes_vente_lignes
    where commande_id='00000000-0000-0000-0000-000000000401') then
    raise exception 'Suppression en cascade de commande archivée bloquée';
  end if;
  begin
    perform public.restaurer_commande_vente('00000000-0000-0000-0000-000000000403');
    raise exception 'Restauration de commande active acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$test$;
rollback;
