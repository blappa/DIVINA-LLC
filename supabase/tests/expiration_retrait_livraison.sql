-- Run only against an isolated test database, inside a rolled-back transaction.
insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1001'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1002'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1003');
insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1011', 'Test', 'Livreur 1', 'LIVREUR', 'e53d63e1-1386-4593-bbf1-c9419bec1001'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1012', 'Test', 'Livreur 2', 'LIVREUR', 'e53d63e1-1386-4593-bbf1-c9419bec1002'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1013', 'Test', 'Proprietaire', 'PROPRIETAIRE', 'e53d63e1-1386-4593-bbf1-c9419bec1003');

insert into public.articles (id, code, nom, prix_vente, quantite)
values ('e53d63e1-1386-4593-bbf1-c9419bec1021', 'TEST-RETRAIT-e53d63e1', 'Article test', 100, 10);
insert into public.commandes_vente (id, reference, cree_par, client, adresse_livraison)
values
  ('e53d63e1-1386-4593-bbf1-c9419bec1031', 'TEST-RETRAIT-e53d63e1-1', 'e53d63e1-1386-4593-bbf1-c9419bec1013', 'Test', 'Test'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1032', 'TEST-RETRAIT-e53d63e1-2', 'e53d63e1-1386-4593-bbf1-c9419bec1013', 'Test', 'Test');
insert into public.commandes_vente_lignes (id, commande_id, article_id, code, produit, quantite, prix_unitaire, total)
values ('e53d63e1-1386-4593-bbf1-c9419bec1041', 'e53d63e1-1386-4593-bbf1-c9419bec1031',
  'e53d63e1-1386-4593-bbf1-c9419bec1021', 'TEST-RETRAIT-e53d63e1', 'Article test', 2, 100, 200);

do $test$
declare
  v_commande uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1031';
  v_recente uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1032';
begin
  if app_private.horaire_acceptation_livreur('2026-12-03 06:59:59+00')
    or not app_private.horaire_acceptation_livreur('2026-12-03 07:00:00+00')
    or not app_private.horaire_acceptation_livreur('2026-12-03 12:59:59+00')
    or app_private.horaire_acceptation_livreur('2026-12-03 13:00:00+00') then
    raise exception 'Les limites 8 h et 14 h du Cameroun sont incorrectes';
  end if;
  if exists (select 1 from public.livraisons_commandes_vente
    where commande_id in (v_commande, v_recente)
      and accepter_avant <> affectee_le + interval '1 hour') then
    raise exception 'Le délai initial des offres ne vaut pas une heure';
  end if;
  -- Accept as a shop employee, then restore the test employee's driver role.
  update public.employes set role = 'GESTIONNAIRE'
  where id = 'e53d63e1-1386-4593-bbf1-c9419bec1011';
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1001', true);
  perform public.accepter_livraison_commande_vente(v_commande);
  perform public.accepter_livraison_commande_vente(v_recente);
  update public.employes set role = 'LIVREUR'
  where id = 'e53d63e1-1386-4593-bbf1-c9419bec1011';
  perform public.scanner_retrait_livraison(v_commande, 'TEST-RETRAIT-e53d63e1');
  update public.livraisons_commandes_vente set acceptee_le = clock_timestamp() - interval '2 hours 1 second'
  where commande_id = v_commande;

  begin
    perform public.scanner_retrait_livraison(v_commande, 'TEST-RETRAIT-e53d63e1');
    raise exception 'Un scan tardif a été accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  update public.livraisons_commandes_vente set acceptee_le = clock_timestamp()
  where commande_id = v_commande;
  perform public.scanner_retrait_livraison(v_commande, 'TEST-RETRAIT-e53d63e1');
  update public.livraisons_commandes_vente set acceptee_le = clock_timestamp() - interval '2 hours 1 second'
  where commande_id = v_commande;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1003', true);
  begin
    perform public.confirmer_retrait_livraison(v_commande);
    raise exception 'Un retrait tardif a été confirmé';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.expirer_livraisons_commandes();
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_commande and statut = 'A_ACCEPTER' and livreur_id is null
      and livreur_retrait_expire_id = 'e53d63e1-1386-4593-bbf1-c9419bec1011'
      and accepter_avant = affectee_le + interval '1 hour'
  ) or exists (
    select 1 from public.scans_retrait_livraison where ligne_id = 'e53d63e1-1386-4593-bbf1-c9419bec1041'
  ) then
    raise exception 'La commande ou les scans ne sont pas remis en attente';
  end if;
  if not exists (select 1 from public.livraisons_commandes_vente
    where commande_id = v_recente and statut = 'EN_COURS') then
    raise exception 'Une acceptation récente a été retirée';
  end if;

  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1001', true);
  if exists (select 1 from public.get_mes_livraisons() where commande_id = v_commande) then
    raise exception 'Offre visible par le livreur expiré';
  end if;
  begin
    perform public.accepter_livraison_commande_vente(v_commande);
    raise exception 'Le livreur expiré a repris sa commande';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1002', true);
  if not exists (select 1 from public.get_mes_livraisons() where commande_id = v_commande)
    or not exists (select 1 from public.get_notifications_livraisons()
      where commande_id = v_commande and type = 'LIVRAISON_REACTIVEE') then
    raise exception 'Offre ou notification absente pour un autre livreur';
  end if;
  if app_private.horaire_acceptation_livreur(clock_timestamp()) then
    perform public.accepter_livraison_commande_vente(v_commande);
  else
    begin
      perform public.accepter_livraison_commande_vente(v_commande);
      raise exception 'Livreur autorisé hors des horaires';
    exception when object_not_in_prerequisite_state then null;
    end;
    perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1003', true);
    perform public.accepter_livraison_commande_vente(v_commande);
  end if;
  perform public.scanner_retrait_livraison(v_commande, 'TEST-RETRAIT-e53d63e1');
  perform public.scanner_retrait_livraison(v_commande, 'TEST-RETRAIT-e53d63e1');
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1003', true);
  perform public.confirmer_retrait_livraison(v_commande);
  update public.livraisons_commandes_vente set acceptee_le = clock_timestamp() - interval '3 hours'
  where commande_id = v_commande;
  perform public.expirer_livraisons_commandes();
  if not exists (select 1 from public.livraisons_commandes_vente
    where commande_id = v_commande and statut = 'EN_COURS'
      and retrait_confirme_le is not null and livrer_avant > clock_timestamp()) then
    raise exception 'Un retrait déjà confirmé a été remis en attente';
  end if;
end
$test$;
