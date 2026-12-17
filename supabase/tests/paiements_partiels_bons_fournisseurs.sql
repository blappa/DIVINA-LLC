-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_manager uuid;
  v_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_bon2 uuid := gen_random_uuid();
  v_ligne uuid := gen_random_uuid();
  v_ligne2 uuid := gen_random_uuid();
  v_fournisseur_usd uuid := gen_random_uuid();
  v_article_usd uuid := gen_random_uuid();
  v_bon_usd uuid := gen_random_uuid();
  v_ligne_usd uuid := gen_random_uuid();
  v_code text := 'TEST-REGLEMENT-' || gen_random_uuid()::text;
  v_key uuid := gen_random_uuid();
  v_paiement_initial uuid;
  v_paiement_final uuid;
  v_lignes jsonb;
  v_bloque boolean := false;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  select auth_user_id into v_manager from public.employes
  where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null or v_manager is null then raise exception 'Profils de test indisponibles'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, 'Test règlement', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article, v_code, 'Test règlement', 200, 100, 0, v_fournisseur);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, devise, total, total_devise
  ) values
    (v_bon, 'TEST-' || v_bon::text, v_fournisseur, v_owner, v_groupe, 'FCFA', 1000, 1000),
    (v_bon2, 'TEST-' || v_bon2::text, v_fournisseur, v_owner, v_groupe, 'FCFA', 1000, 1000);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values
    (v_ligne, v_bon, v_article, v_code, 'Test', 10, 100, 100),
    (v_ligne2, v_bon2, v_article, v_code, 'Test', 10, 100, 100);
  update public.tresorerie_comptes set solde = 400 where type = 'ESPECE';
  if not found then raise exception 'Compte espèces indisponible'; end if;

  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 2, 'montant', 200));
  v_paiement_initial := gen_random_uuid();
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon, v_paiement_initial, 'PAIEMENT', 200, 'EXTERNE', null, 'VIREMENT', v_lignes);
  v_bloque := false;
  begin
    perform public.enregistrer_reglement_fournisseur(
      v_bon, gen_random_uuid(), 'REMBOURSEMENT', 100, 'EXTERNE', null, 'VIREMENT',
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 100))
    );
  exception when insufficient_privilege then v_bloque := true;
  end;
  if not v_bloque then
    raise exception 'Remboursement sans règlement initial associé autorisé';
  end if;
  execute 'reset role';
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 400 then
    raise exception 'Un paiement externe a modifié la trésorerie';
  end if;

  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 3, 'montant', 300));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon, v_key, 'PAIEMENT', 300, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  perform public.enregistrer_reglement_fournisseur(v_bon, v_key, 'PAIEMENT', 300, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  execute 'reset role';
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 100
    or (select count(*) from public.tresorerie_mouvements where cle_operation = v_key) <> 1
    or app_private.montant_regle_bon(v_bon) <> 500
    or (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Paiement partiel interne ou idempotence incorrecte';
  end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs_lignes set qte_commandee = 4 where id = v_ligne;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Quantité déjà payée modifiée'; end if;
  v_bloque := false;
  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 2, 'montant', 200));
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_reglement_fournisseur(v_bon, gen_random_uuid(), 'PAIEMENT', 200, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  exception when numeric_value_out_of_range then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque or app_private.montant_regle_bon(v_bon) <> 500
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 100 then
    raise exception 'Solde insuffisant non refusé atomiquement';
  end if;

  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 100));
  execute 'set local role authenticated';
  perform public.rembourser_reglement_fournisseur(
    v_paiement_initial, gen_random_uuid(), 50, 'INTERNE', 'ESPECE', 'ESPECE',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 50))
  );
  perform public.rembourser_reglement_fournisseur(
    v_paiement_initial, gen_random_uuid(), 50, 'INTERNE', 'ESPECE', 'ESPECE',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 50))
  );
  execute 'reset role';
  if app_private.montant_regle_bon(v_bon) <> 400
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 200 then
    raise exception 'Remboursement interne incorrect';
  end if;
  v_bloque := false;
  execute 'set local role authenticated';
  begin
    perform public.rembourser_reglement_fournisseur(
      v_paiement_initial, gen_random_uuid(), 150, 'INTERNE', 'ESPECE', 'ESPECE',
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 2, 'montant', 150))
    );
  exception when invalid_parameter_value then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 200 then
    raise exception 'Remboursement supérieur au règlement initial accepté';
  end if;
  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 6, 'montant', 600));
  v_paiement_final := gen_random_uuid();
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon, v_paiement_final, 'PAIEMENT', 600, 'EXTERNE', null, 'VIREMENT', v_lignes);
  execute 'reset role';
  if not (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Paiement intégral non détecté';
  end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs_lignes set prix_achat = 99 where id = v_ligne;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Bon payé modifiable'; end if;
  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 100));
  execute 'set local role authenticated';
  perform public.rembourser_reglement_fournisseur(
    v_paiement_final, gen_random_uuid(), 100, 'EXTERNE', null, 'VIREMENT', v_lignes
  );
  execute 'reset role';
  if (select payee from public.commandes_fournisseurs where id = v_bon)
    or app_private.montant_regle_bon(v_bon) <> 900
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 200 then
    raise exception 'Remboursement externe ou réouverture incorrecte';
  end if;
  execute 'set local role authenticated';
  if (select count(*) from public.get_reglements_fournisseur(v_bon)) <> 6
    or (select count(*) from public.get_reglements_fournisseur(v_bon) v
        where v ->> 'type' = 'REMBOURSEMENT') <> 3
    or (select count(*) from public.get_reglements_fournisseur(v_bon) v
        where v ->> 'type' = 'REMBOURSEMENT'
          and v ->> 'remboursement_de' = v_paiement_initial::text) <> 1
    or (select count(*) from public.get_reglements_fournisseur(v_bon) v
        where v ->> 'type' = 'REMBOURSEMENT'
          and v ->> 'remboursement_de' = v_paiement_final::text) <> 1
    or (select ((v -> 'lignes' -> 0) ->> 'montant_remboursable')::numeric
        from public.get_reglements_fournisseur(v_bon) v
        where v ->> 'id' = v_paiement_initial::text) <> 100 then
    raise exception 'Historique des paiements ou remboursements incorrect';
  end if;
  execute 'reset role';

  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne2, 'quantite', 1, 'montant', 100));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon2, gen_random_uuid(), 'PAIEMENT', 100, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  perform public.enregistrer_reglement_fournisseur(v_bon2, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT', v_lignes);
  execute 'reset role';
  if app_private.montant_regle_bon(v_bon2) <> 200
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 100 then
    raise exception 'Enchaînement interne puis externe incorrect';
  end if;
  execute 'set local role authenticated';
  perform public.marquer_bon_fournisseur_paye(v_bon2);
  perform public.marquer_bon_fournisseur_paye(v_bon2);
  execute 'reset role';
  if app_private.montant_regle_bon(v_bon2) <> 1000
    or not (select payee from public.commandes_fournisseurs where id = v_bon2)
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 100 then
    raise exception 'Paiement historique compatible ou idempotent incorrect';
  end if;

  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur_usd, 'Test USD', 'ETRANGER');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, prix_achat_usd, quantite, fournisseur_id)
  values (v_article_usd, v_code || '-USD', 'Test USD', 100000, 60000, 100, 0, v_fournisseur_usd);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, devise, total, total_devise
  ) values (v_bon_usd, 'TEST-' || v_bon_usd::text, v_fournisseur_usd, v_owner, v_groupe, 'USD', 60000, 100);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values (v_ligne_usd, v_bon_usd, v_article_usd, v_code || '-USD', 'Test USD', 1, 60000, 100);
  update public.tresorerie_comptes set solde = 20000 where type = 'ESPECE';
  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_usd, 'quantite', 1, 'montant', 10));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon_usd, gen_random_uuid(), 'PAIEMENT', 10, 'EXTERNE', null, 'VIREMENT', v_lignes);
  execute 'reset role';
  v_bloque := false;
  v_lignes := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne_usd, 'quantite', 1, 'montant', 20));
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_reglement_fournisseur(v_bon_usd, gen_random_uuid(), 'PAIEMENT', 20, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  exception when invalid_parameter_value then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque or app_private.montant_regle_bon(v_bon_usd) <> 10
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 20000 then
    raise exception 'Paiement USD sans taux non refusé';
  end if;
  execute 'set local role authenticated';
  perform public.renseigner_taux_bon_fournisseur(v_bon_usd, 600);
  perform public.renseigner_taux_bon_fournisseur(v_bon_usd, 600);
  v_bloque := false;
  begin
    perform public.renseigner_taux_bon_fournisseur(v_bon_usd, 650);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Modification du taux historique autorisée'; end if;
  perform public.enregistrer_reglement_fournisseur(v_bon_usd, gen_random_uuid(), 'PAIEMENT', 20, 'INTERNE', 'ESPECE', 'ESPECE', v_lignes);
  execute 'reset role';
  if app_private.montant_regle_bon(v_bon_usd) <> 30
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> 8000 then
    raise exception 'Conversion USD au taux du bon incorrecte';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  v_bloque := false;
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_reglement_fournisseur(v_bon2, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT', v_lignes);
  exception when insufficient_privilege then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque then raise exception 'Paiement autorisé au gestionnaire'; end if;
end
$test$;