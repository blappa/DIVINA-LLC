-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_owner_user uuid;
  v_owner uuid;
  v_manager uuid;
  v_manager_user uuid;
  v_article uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
  v_commande uuid;
  v_ligne uuid;
  v_depense uuid;
  v_reference text;
  v_photo text;
  v_mode text;
  v_compte text;
  v_initial bigint;
  v_stock integer;
begin
  select id, auth_user_id into strict v_owner, v_owner_user
  from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select id, auth_user_id into strict v_manager, v_manager_user
  from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);

  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test transactionnel', 1000, 500, 10)
  returning id into v_article;

  foreach v_mode in array array['ESPECES', 'MOMO', 'ORANGE_MONEY'] loop
    v_compte := case when v_mode = 'ESPECES' then 'ESPECE' else 'MOMO' end;
    select solde into strict v_initial from public.tresorerie_comptes where type = v_compte;
    select quantite into strict v_stock from public.articles where id = v_article;
    v_reference := 'TEST-' || gen_random_uuid()::text;
    insert into public.commandes_vente (
      reference, cree_par, client, adresse_livraison, statut, total,
      montant_marchandise, frais_livraison
    ) values (
      v_reference, v_owner, 'Client test', 'Adresse test', 'A_VALIDER', 1300, 1000, 300
    ) returning id into v_commande;
    insert into public.commandes_vente_lignes (
      commande_id, article_id, code, produit, quantite, prix_unitaire, total
    ) values (
      v_commande, v_article, v_code, 'Article test transactionnel', 1, 1000, 1000
    ) returning id into v_ligne;
    update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_commande;
    delete from public.livraisons_commandes_vente where commande_id = v_commande;
    perform public.confirmer_livraison_commande_vente(v_commande, v_mode);
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_initial + 1000
      or (select count(*) from public.tresorerie_mouvements
          where reference_vente_id = v_commande and type = 'VERSEMENT'
            and numero_commande = v_reference and compte_dest_type = v_compte
            and montant = 1000) <> 1 then
      raise exception 'Vente % ou frais de livraison mal enregistrés', v_mode;
    end if;
    update public.commandes_vente
    set updated_at = now(), frais_livraison = 500, total = 1500
    where id = v_commande;
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_initial + 1000 then
      raise exception 'La modification des frais de livraison a modifié le solde';
    end if;
    if (select count(*) from public.tresorerie_mouvements where reference_vente_id = v_commande) <> 1 then
      raise exception 'Mouvement de vente dupliqué';
    end if;

    v_photo := format('retours/%s/%s/test.jpg', v_commande, v_ligne);
    if v_mode <> 'ORANGE_MONEY' then
      update public.commandes_vente set livree_le = now() - interval '3 days' where id = v_commande;
      perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
      begin
        perform public.demander_retour_commande_vente(
          v_commande, 'Motif test',
          jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'photo', v_photo))
        );
        raise exception 'Demande tardive autorisée';
      exception when insufficient_privilege then null;
      end;
      update public.commandes_vente set livree_le = now() where id = v_commande;
    end if;
    perform public.demander_retour_commande_vente(
      v_commande, 'Motif test',
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'photo', v_photo))
    );
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_initial + 1000 then
      raise exception 'Solde modifié avant le retour';
    end if;
    if v_mode <> 'ORANGE_MONEY' then
      perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
      perform public.decider_retour_commande_vente(v_commande, true, null);
    elsif not exists (
      select 1 from public.commandes_vente where id = v_commande and statut = 'IMPRESSION_CODE_BARRE'
    ) then
      raise exception 'Retour propriétaire non autorisé directement';
    end if;
    perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
    perform public.terminer_impression_retour_commande_vente(v_commande);
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_initial
      or (select quantite from public.articles where id = v_article) <> v_stock
      or not exists (select 1 from public.commandes_vente where id = v_commande and statut = 'RETOURNEE')
      or exists (select 1 from public.ventes where commande_vente_id = v_commande and annulee_le is null)
      or (select count(*) from public.tresorerie_mouvements
          where commande_id = v_commande and type = 'RETRAIT'
            and compte_source_type = v_compte and montant = 1000) <> 1 then
      raise exception 'Retour % incorrect', v_mode;
    end if;
    begin
      perform public.terminer_impression_retour_commande_vente(v_commande);
      raise exception 'Retour exécuté deux fois';
    exception when insufficient_privilege then null;
    end;
    perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  end loop;

  select solde into strict v_initial from public.tresorerie_comptes where type = 'ESPECE';
  insert into public.depenses (libelle, montant, cree_par, statut_validation, mode_retrait)
  values ('Dépense test transactionnelle', 200, v_owner, 'VALIDEE', 'ESPECE')
  returning id into v_depense;
  update public.depenses set description = 'Actualisation' where id = v_depense;
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_initial - 200
    or (select count(*) from public.tresorerie_mouvements
        where depense_id = v_depense and type = 'RETRAIT'
          and compte_source_type = 'ESPECE') <> 1
    or not exists (
      select 1 from public.obtenir_historique_mouvements(100) m
      join public.depenses d on d.numero_depense = m.numero_depense
      where d.id = v_depense
    ) then
    raise exception 'Dépense non enregistrée ou référence absente';
  end if;

  select solde into strict v_initial from public.tresorerie_comptes where type = 'MOMO';
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  insert into public.depenses (libelle, montant, cree_par, statut_validation, mode_retrait)
  values ('Dépense à valider', 300, v_manager, 'EN_ATTENTE_PROPRIETAIRE', 'MOMO')
  returning id into v_depense;
  if (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_initial then
    raise exception 'Dépense en attente débitée';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  update public.depenses set statut_validation = 'VALIDEE' where id = v_depense;
  update public.depenses set statut_validation = 'VALIDEE' where id = v_depense;
  if (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_initial - 300
    or (select count(*) from public.tresorerie_mouvements where depense_id = v_depense) <> 1 then
    raise exception 'Validation de dépense non idempotente';
  end if;
end
$test$;

do $prepare$
declare
  v_owner public.employes%rowtype;
  v_manager public.employes%rowtype;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select * into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('test.owner_user', v_owner.auth_user_id::text, true);
  perform set_config('test.owner_id', v_owner.id::text, true);
  perform set_config('test.manager_user', v_manager.auth_user_id::text, true);
  perform set_config('test.manager_id', v_manager.id::text, true);
end
$prepare$;
set local role authenticated;
do $rls$
declare
  v_depense uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  insert into public.depenses (libelle, montant, cree_par, statut_validation, mode_retrait)
  values ('Dépense RLS test', 100, current_setting('test.manager_id')::uuid, 'EN_ATTENTE_PROPRIETAIRE', 'ESPECE')
  returning id into v_depense;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  update public.depenses
  set statut_validation = 'VALIDEE',
      validee_par_proprietaire = current_setting('test.owner_id')::uuid,
      validee_le_proprietaire = now()
  where id = v_depense;
  if not found then raise exception 'La validation RLS a échoué'; end if;
  if not exists (
    select 1 from public.obtenir_historique_mouvements(100) m
    join public.depenses d on d.numero_depense = m.numero_depense
    where d.id = v_depense and m.montant = 100
  ) then
    raise exception 'Mouvement RLS absent';
  end if;
end
$rls$;
reset role;

do $prepare_retour$
declare
  v_owner uuid := current_setting('test.owner_id')::uuid;
  v_article uuid;
  v_commande uuid;
  v_ligne uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test RLS retour', 1000, 500, 10)
  returning id into v_article;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (
    v_code, v_owner, 'Client test', 'Adresse test', 'A_VALIDER', 1000, 1000
  ) returning id into v_commande;
  insert into public.commandes_vente_lignes (
    commande_id, article_id, code, produit, quantite, prix_unitaire, total
  ) values (
    v_commande, v_article, v_code, 'Article test RLS retour', 1, 1000, 1000
  ) returning id into v_ligne;
  update public.commandes_vente set statut = 'EN_ATTENTE' where id = v_commande;
  delete from public.livraisons_commandes_vente where commande_id = v_commande;
  perform public.confirmer_livraison_commande_vente(v_commande, 'ESPECES');
  perform set_config('test.commande', v_commande::text, true);
  perform set_config('test.ligne', v_ligne::text, true);
end
$prepare_retour$;

set local role authenticated;
do $retour_rls$
declare
  v_commande uuid := current_setting('test.commande')::uuid;
  v_ligne uuid := current_setting('test.ligne')::uuid;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  perform public.demander_retour_commande_vente(
    v_commande, 'Motif test RLS',
    jsonb_build_array(jsonb_build_object(
      'ligne_id', v_ligne,
      'photo', format('retours/%s/%s/test.jpg', v_commande, v_ligne)
    ))
  );
  begin
    perform public.terminer_impression_retour_commande_vente(v_commande);
    raise exception 'Retour exécuté sans validation propriétaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  perform public.decider_retour_commande_vente(v_commande, true, null);
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  perform public.terminer_impression_retour_commande_vente(v_commande);
  if not exists (
    select 1 from public.commandes_vente
    where id = v_commande and statut = 'RETOURNEE'
  ) then
    raise exception 'Statut retourné absent pour le gestionnaire';
  end if;
end
$retour_rls$;
reset role;
