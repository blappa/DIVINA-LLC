-- À exécuter avec la migration dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_fournisseur uuid;
  v_article uuid;
  v_bon uuid;
  v_demande uuid;
begin
  insert into auth.users(id) values (v_owner), (v_manager);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner),
           ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.fournisseurs(nom, localisation)
    values ('Test bon ' || gen_random_uuid(), 'CAMEROUN')
    returning id into v_fournisseur;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
    values ('TEST-ARCHIVE-APP-' || gen_random_uuid(), 'Test archive', 100, 50, 0, v_fournisseur)
    returning id into v_article;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut)
    values ('TEST-' || gen_random_uuid(), v_fournisseur, 'EN_ATTENTE')
    returning id into v_bon;
  insert into public.commandes_fournisseurs_lignes(
    commande_id, article_id, code, produit, qte_commandee, prix_achat
  )
    select v_bon, v_article, code, nom, 1, 50
    from public.articles where id = v_article;
  insert into public.demandes_approvisionnement(
    reference, article_id, employe_id, quantite, statut, motif
  )
    select 'APP-' || gen_random_uuid(), v_article, id, 1, 'REFUSEE', 'Test'
    from public.employes where auth_user_id = v_manager
    returning id into v_demande;
  perform set_config('test.archive_app_owner', v_owner::text, true);
  perform set_config('test.archive_app_manager', v_manager::text, true);
  perform set_config('test.archive_app_bon', v_bon::text, true);
  perform set_config('test.archive_app_demande', v_demande::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_bon uuid := current_setting('test.archive_app_bon')::uuid;
  v_demande uuid := current_setting('test.archive_app_demande')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.archive_app_manager'), true);
  if exists (
    select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text
  ) then
    raise exception 'Le gestionnaire voit un bon sans autorisation';
  end if;
  if not exists (
    select 1 from public.get_demandes_approvisionnement() d
    where d.id = v_demande and d.statut = 'REFUSEE'
  ) or exists (
    select 1 from public.get_demandes_approvisionnement_archivees() d
    where d.id = v_demande
  ) then
    raise exception 'La demande refusée est absente ou déjà archivée';
  end if;

  perform set_config('request.jwt.claim.sub', current_setting('test.archive_app_owner'), true);
  perform public.definir_acces_reception_fournisseur(v_bon, true);
  perform set_config('request.jwt.claim.sub', current_setting('test.archive_app_manager'), true);
  if not exists (
    select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text
      and (b ->> 'payee')::boolean = false
      and (b ->> 'reception_gestionnaire_autorisee')::boolean = true
  ) then
    raise exception 'Le gestionnaire ne voit pas le bon qui lui est autorisé';
  end if;
  if public.verifier_acces_reception_fournisseur(v_bon) then
    raise exception 'La réception du bon impayé est autorisée';
  end if;

  perform public.archiver_demande_approvisionnement(v_demande);
  if exists (
    select 1 from public.get_demandes_approvisionnement() d
    where d.id = v_demande
  ) or not exists (
    select 1 from public.get_demandes_approvisionnement_archivees() d
    where d.id = v_demande and d.statut = 'REFUSEE'
  ) then
    raise exception 'La demande archivée n’est pas isolée dans les archives';
  end if;
  perform public.supprimer_demande_approvisionnement_archivee(v_demande);
  if exists (
    select 1 from public.get_demandes_approvisionnement_archivees() d
    where d.id = v_demande
  ) then
    raise exception 'La demande supprimée demeure dans les archives';
  end if;
end
$test$;
reset role;
