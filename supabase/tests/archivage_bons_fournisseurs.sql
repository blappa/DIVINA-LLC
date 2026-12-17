-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_employe uuid;
  v_fournisseur uuid;
  v_article uuid;
  v_objectif uuid;
  v_simulation uuid;
  v_groupe uuid := gen_random_uuid();
  v_recu uuid;
  v_annule uuid;
  v_encours uuid;
begin
  insert into auth.users(id) values (v_owner), (v_manager);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner)
    returning id into v_employe;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.fournisseurs(nom, localisation)
    values ('Test archives ' || gen_random_uuid(), 'CAMEROUN') returning id into v_fournisseur;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
    values ('TEST-ARCHIVE-' || gen_random_uuid(), 'Test', 100, 50, 0, v_fournisseur)
    returning id into v_article;
  insert into public.objectifs_ca(cree_par, montant_cible, debut, fin, statut)
    values (v_employe, 100, current_date, current_date + 30, 'TERMINE') returning id into v_objectif;
  insert into public.simulations_objectif(
    cree_par, objectif_id, montant_cible, debut, fin, fin_initiale,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree, groupe_id
  ) values (v_employe, v_objectif, 100, current_date, current_date + 30,
    current_date + 30, 50, 100, 1, true, v_groupe) returning id into v_simulation;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, simulation_id, groupe_id)
    values ('TEST-ARCHIVE-' || gen_random_uuid(), v_fournisseur, 'EN_ATTENTE', v_simulation, v_groupe)
    returning id into v_annule;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, groupe_id)
    values ('TEST-ARCHIVE-' || gen_random_uuid(), v_fournisseur, 'RECUE', v_groupe)
    returning id into v_recu;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, groupe_id)
    values ('TEST-ARCHIVE-' || gen_random_uuid(), v_fournisseur, 'PARTIELLE', v_groupe)
    returning id into v_encours;
  insert into public.commandes_fournisseurs_lignes(commande_id, article_id, code, produit, qte_commandee, qte_recue, prix_achat)
    select v_recu, v_article, code, nom, 1, 1, 50 from public.articles where id = v_article;
  insert into public.mouvements_stock(article_id, type, variation, reference_type, reference_id)
    values (v_article, 'RECEPTION', 1, 'COMMANDE_FOURNISSEUR', v_recu);
  perform set_config('test.archive_owner', v_owner::text, true);
  perform set_config('test.archive_manager', v_manager::text, true);
  perform set_config('test.archive_recu', v_recu::text, true);
  perform set_config('test.archive_annule', v_annule::text, true);
  perform set_config('test.archive_encours', v_encours::text, true);
  perform set_config('test.archive_simulation', v_simulation::text, true);
  perform set_config('test.archive_objectif', v_objectif::text, true);
  perform set_config('test.archive_fournisseur', v_fournisseur::text, true);
  perform set_config('test.archive_groupe', v_groupe::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_recu uuid := current_setting('test.archive_recu')::uuid;
  v_annule uuid := current_setting('test.archive_annule')::uuid;
  v_encours uuid := current_setting('test.archive_encours')::uuid;
  v_simulation uuid := current_setting('test.archive_simulation')::uuid;
  v_objectif uuid := current_setting('test.archive_objectif')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.archive_manager'), true);
  begin
    perform public.archiver_bon_fournisseur(v_recu);
    perform set_config('request.jwt.claim.sub', current_setting('test.archive_manager'), true);
    begin
      perform public.restaurer_bon_fournisseur(v_recu);
      raise exception 'Restauration par le gestionnaire acceptée';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.supprimer_bon_fournisseur_archive(v_recu);
      raise exception 'Suppression par le gestionnaire acceptée';
    exception when insufficient_privilege then null;
    end;
    perform set_config('request.jwt.claim.sub', current_setting('test.archive_owner'), true);
    raise exception 'Archivage par le gestionnaire accepté';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.archive_owner'), true);
  perform public.archiver_bon_fournisseur(v_encours);
  if not exists (select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_encours::text and b ->> 'statut' = 'PARTIELLE'
      and (b ->> 'archive')::boolean) then
    raise exception 'Le bon en cours doit être archivé sans annulation';
  end if;
  perform public.restaurer_bon_fournisseur(v_encours);
  perform public.archiver_bon_fournisseur(v_recu);
  if not exists (select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_recu::text and (b ->> 'archive')::boolean) then
    raise exception 'Bon reçu absent des archives';
  end if;
  begin
    perform public.marquer_bon_fournisseur_paye(v_recu);
    raise exception 'Modification du bon archivé acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.restaurer_bon_fournisseur(v_recu);
  if not exists (select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_recu::text and b ->> 'statut' = 'RECUE'
      and not (b ->> 'archive')::boolean) then
    raise exception 'Le statut reçu n’a pas été restauré';
  end if;
  perform public.annuler_bon_fournisseur(v_annule);
  if not exists (select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_annule::text and (b ->> 'archive')::boolean) then
    raise exception 'Bon annulé absent des archives';
  end if;
  perform public.restaurer_bon_fournisseur(v_annule);
  if not exists (select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_annule::text and b ->> 'statut' = 'EN_ATTENTE'
      and not (b ->> 'archive')::boolean) then
    raise exception 'Bon annulé non réactivé';
  end if;
  if not exists (select 1 from public.simulations_objectif
    where id = v_simulation and annulee_le is null and bon_commande_cree) or
    not exists (select 1 from public.objectifs_ca where id = v_objectif and statut = 'TERMINE') then
    raise exception 'Simulation ou statut initial de l’objectif non restauré';
  end if;
  perform public.annuler_bon_fournisseur(v_annule);
  perform public.resimuler_simulation_annulee(v_simulation);
  begin
    perform public.restaurer_bon_fournisseur(v_annule);
    raise exception 'Restauration malgré simulation réactivée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.archiver_bon_fournisseur(v_recu);
  perform public.supprimer_bon_fournisseur_archive(v_recu);
  if exists (select 1 from public.get_bons_fournisseurs_devise() b where b ->> 'id' = v_recu::text)
    or not exists (select 1 from public.mouvements_stock where reference_id = v_recu) then
    raise exception 'Suppression ou préservation des mouvements incorrecte';
  end if;
  begin
    perform public.restaurer_bon_fournisseur(v_recu);
    raise exception 'Restauration d’un bon supprimé acceptée';
  exception when no_data_found then null;
  end;
end
$test$;
reset role;

do $test_lignes$
begin
  begin
    update public.commandes_fournisseurs_lignes set qte_recue = 0
      where commande_id = current_setting('test.archive_recu')::uuid;
    raise exception 'Modification de ligne archivée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  if not exists (
    select 1 from public.commandes_fournisseurs c
    join public.commandes_fournisseurs_lignes l on l.commande_id = c.id
    where c.id = current_setting('test.archive_recu')::uuid
      and c.supprime_le is not null and l.qte_recue = 1
  ) then
    raise exception 'La fiche technique ou ses lignes ont été perdues';
  end if;
end
$test_lignes$;

do $test_automatique$
declare
  v_ancien uuid;
  v_recent uuid;
  v_en_cours uuid;
  v_fournisseur uuid := current_setting('test.archive_fournisseur')::uuid;
  v_groupe uuid := current_setting('test.archive_groupe')::uuid;
  v_revision bigint;
begin
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, groupe_id)
  values ('TEST-AUTO-' || gen_random_uuid(), v_fournisseur, 'RECUE', v_groupe)
  returning id into v_ancien;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, groupe_id)
  values ('TEST-AUTO-' || gen_random_uuid(), v_fournisseur, 'RECUE', v_groupe)
  returning id into v_recent;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut, groupe_id)
  values ('TEST-AUTO-' || gen_random_uuid(), v_fournisseur, 'PARTIELLE', v_groupe)
  returning id into v_en_cours;

  update public.commandes_fournisseurs
  set reception_terminee_le = now() - interval '1 month' - interval '1 second'
  where id in (v_ancien, v_en_cours);
  update public.commandes_fournisseurs
  set reception_terminee_le = now() - interval '1 month' + interval '1 second'
  where id = v_recent;
  select revision into v_revision from public.evenements_reception_fournisseur
  where commande_id = v_ancien;

  perform app_private.archiver_anciens_bons_fournisseurs();
  if not exists (select 1 from public.commandes_fournisseurs
    where id = v_ancien and archive_le is not null and statut = 'RECUE')
    or exists (select 1 from public.commandes_fournisseurs
      where id in (v_recent, v_en_cours) and archive_le is not null) then
    raise exception 'Seul le bon reçu depuis plus d’un mois doit être archivé';
  end if;
  if (select revision from public.evenements_reception_fournisseur
      where commande_id = v_ancien) is distinct from coalesce(v_revision, 0) + 1 then
    raise exception 'L’archivage doit être signalé aux écrans ouverts';
  end if;
  perform public.restaurer_bon_fournisseur(v_ancien);
  perform app_private.archiver_anciens_bons_fournisseurs();
  if not exists (select 1 from public.commandes_fournisseurs
    where id = v_ancien and archive_le is not null and statut = 'RECUE') then
    raise exception 'Le bon ancien restauré doit être réarchivé';
  end if;
end
$test_automatique$;
