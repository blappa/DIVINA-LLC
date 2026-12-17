-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_gestionnaire_auth uuid;
  v_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_ligne uuid := gen_random_uuid();
  v_sous1 uuid;
  v_sous2 uuid;
  v_ligne1 uuid;
  v_ligne2 uuid;
  v_paiement_remboursable uuid;
  v_paiement_sous_bon uuid;
  v_cle_retour uuid;
  v_version timestamptz;
  v_code text := 'TEST-SOUS-BON-' || gen_random_uuid()::text;
  v_key uuid := gen_random_uuid();
  v_choix jsonb;
  v_reglement jsonb;
  v_info jsonb;
  v_bloque boolean;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, 'Test sous-bon', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article, v_code, 'Test sous-bon', 200, 100, 0, v_fournisseur);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, devise, total, total_devise,
    reception_gestionnaire_autorisee
  ) values (v_bon, 'TEST-' || v_bon::text, v_fournisseur, v_owner, v_groupe, 'FCFA', 1000, 1000, true);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values (v_ligne, v_bon, v_article, v_code, 'Test', 10, 100, 100);

  v_reglement := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 100));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon, gen_random_uuid(), 'PAIEMENT', 100, 'EXTERNE', null, 'VIREMENT', v_reglement);
  execute 'reset role';
  v_bloque := false;
  begin
    perform public.creer_sous_bon_fournisseur(
      v_bon, gen_random_uuid(), jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 10))
    );
  exception when invalid_parameter_value then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Quantité payée transférable'; end if;
  v_choix := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 3));
  execute 'set local role authenticated';
  v_sous1 := (public.creer_sous_bon_fournisseur(v_bon, v_key, v_choix) ->> 'id')::uuid;
  if (public.creer_sous_bon_fournisseur(v_bon, v_key, v_choix) ->> 'id')::uuid <> v_sous1 then
    raise exception 'La répétition a créé un second sous-bon';
  end if;
  v_sous2 := (public.creer_sous_bon_fournisseur(
    v_bon, gen_random_uuid(), jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 2))
  ) ->> 'id')::uuid;
  execute 'reset role';
  select id into strict v_ligne1 from public.commandes_fournisseurs_lignes where commande_id = v_sous1;
  select id into strict v_ligne2 from public.commandes_fournisseurs_lignes where commande_id = v_sous2;
  if (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne) <> 5
    or (select total_devise from public.commandes_fournisseurs where id = v_bon) <> 500
    or (select total_devise from public.commandes_fournisseurs where id = v_sous1) <> 300
    or (select total_devise from public.commandes_fournisseurs where id = v_sous2) <> 200
    or (select sum(qte_commandee) from public.commandes_fournisseurs_lignes
        where commande_id in (v_bon, v_sous1, v_sous2)) <> 10 then
    raise exception 'Quantités ou montants des sous-bons incorrects';
  end if;
  select updated_at into strict v_version
  from public.commandes_fournisseurs where id = v_sous1;
  execute 'set local role authenticated';
  perform public.modifier_sous_bon_fournisseur(
    v_sous1, v_version,
    jsonb_build_array(jsonb_build_object(
      'id', v_ligne1, 'code', v_code, 'quantite', 2, 'prix_devise', 100
    ))
  );
  execute 'reset role';
  if (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne1) <> 2
    or (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne) <> 6
    or (select total_devise from public.commandes_fournisseurs where id = v_sous1) <> 200
    or (select total_devise from public.commandes_fournisseurs where id = v_bon) <> 600 then
    raise exception 'Le retrait du sous-bon ne réintègre pas les quantités au parent';
  end if;
  select updated_at into strict v_version
  from public.commandes_fournisseurs where id = v_sous1;
  v_bloque := false;
  execute 'set local role authenticated';
  begin
    perform public.modifier_sous_bon_fournisseur(
      v_sous1, v_version,
      jsonb_build_array(jsonb_build_object(
        'id', v_ligne1, 'source_parent_line_id', v_ligne,
        'code', v_code, 'quantite', 99, 'prix_devise', 100
      ))
    );
  exception when invalid_parameter_value then v_bloque := true;
  end;
  execute 'reset role';
  if not v_bloque then
    raise exception 'Le sous-bon peut dépasser la quantité disponible du parent';
  end if;
  execute 'set local role authenticated';
  perform public.modifier_sous_bon_fournisseur(
    v_sous1, v_version,
    jsonb_build_array(jsonb_build_object(
      'id', v_ligne1, 'source_parent_line_id', v_ligne,
      'code', v_code, 'quantite', 3, 'prix_devise', 100
    ))
  );
  execute 'reset role';
  if (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne1) <> 3
    or (select qte_commandee from public.commandes_fournisseurs_lignes where id = v_ligne) <> 5
    or (select total_devise from public.commandes_fournisseurs where id = v_sous1) <> 300
    or (select total_devise from public.commandes_fournisseurs where id = v_bon) <> 500
    or (select sum(qte_commandee) from public.commandes_fournisseurs_lignes
        where commande_id in (v_bon, v_sous1, v_sous2)) <> 10 then
    raise exception 'L’ajout au sous-bon ne synchronise pas ses quantités et montants';
  end if;
  v_reglement := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 3, 'montant', 300));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_sous1, gen_random_uuid(), 'PAIEMENT', 300, 'EXTERNE', null, 'VIREMENT', v_reglement);
  select valeur into strict v_info from public.get_bons_fournisseurs_devise() valeur
  where valeur ->> 'id' = v_bon::text;
  if v_info ->> 'statut_paiement' <> 'PARTIEL'
    or (v_info ->> 'montant_du')::numeric <> 1000
    or (v_info ->> 'montant_regle')::numeric <> 400
    or (v_info ->> 'reste_a_payer')::numeric <> 600 then
    raise exception 'Affichage du paiement global incorrect : %', v_info;
  end if;
  select valeur into strict v_info from public.get_bons_fournisseurs_devise() valeur
  where valeur ->> 'id' = v_sous1::text;
  if v_info ->> 'bon_principal_id' <> v_bon::text
    or v_info ->> 'statut_paiement' <> 'PAYE'
    or (v_info ->> 'reste_a_payer')::numeric <> 0 then
    raise exception 'Affichage du sous-bon incorrect : %', v_info;
  end if;
  execute 'reset role';
  select auth_user_id into strict v_gestionnaire_auth from public.employes
  where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  update public.employes set groupe_id = v_groupe where auth_user_id = v_gestionnaire_auth;
  perform set_config('request.jwt.claim.sub', v_gestionnaire_auth::text, true);
  execute 'set local role authenticated';
  select valeur into strict v_info from public.get_bons_fournisseurs_devise() valeur
  where valeur ->> 'id' = v_sous1::text;
  if v_info ->> 'bon_principal_id' <> v_bon::text
    or v_info ->> 'montant_du' is not null or v_info ->> 'montant_regle' is not null
    or v_info ->> 'reste_a_payer' is not null or v_info ->> 'statut_paiement' is not null then
    raise exception 'Confidentialité ou autorisation de réception incorrecte';
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  if (select payee from public.commandes_fournisseurs where id = v_bon)
    or not (select payee from public.commandes_fournisseurs where id = v_sous1) then
    raise exception 'Premier sous-bon payé ou statut global incorrect';
  end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs_lignes
    set prix_devise = 99 where id = v_ligne1;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then
    raise exception 'Un sous-bon entièrement payé reste modifiable';
  end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs set statut = 'ANNULEE' where id = v_bon;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Annulation de la famille payée autorisée'; end if;
  v_reglement := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 4, 'montant', 400));
  v_paiement_remboursable := gen_random_uuid();
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(v_bon, v_paiement_remboursable, 'PAIEMENT', 400, 'EXTERNE', null, 'VIREMENT', v_reglement);
  if not public.verifier_acces_reception_fournisseur(v_bon)
    or public.verifier_acces_reception_fournisseur(v_sous2) then
    raise exception 'Paiement local et accès à la réception incohérents';
  end if;
  select valeur into strict v_info from public.get_bons_fournisseurs_devise() valeur
  where valeur ->> 'id' = v_bon::text;
  if v_info ->> 'statut_paiement' <> 'PARTIEL'
    or (v_info ->> 'paye_localement')::boolean is not true then
    raise exception 'Le principal doit être localement payé mais globalement partiel';
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', v_gestionnaire_auth::text, true);
  execute 'set local role authenticated';
  if not public.verifier_acces_reception_fournisseur(v_bon) then
    raise exception 'Réception du principal payé localement refusée au gestionnaire autorisé';
  end if;
  perform public.receptionner_commande_fournisseur_ligne(v_bon, v_code, v_ligne);
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  execute 'set local role authenticated';
  perform public.marquer_bon_fournisseur_paye(v_bon);
  execute 'reset role';
  if not (select payee from public.commandes_fournisseurs where id = v_bon)
    or not (select payee from public.commandes_fournisseurs where id = v_sous1)
    or not (select payee from public.commandes_fournisseurs where id = v_sous2)
    or app_private.montant_regle_bon(v_sous2) <> 200
    or (select count(*) from public.get_reglements_fournisseur(v_sous2) v
        where v ->> 'type' = 'PAIEMENT') <> 1 then
    raise exception 'Le paiement global doit régler tous les sous-bons et créer leur historique';
  end if;
  v_bloque := false;
  begin
    perform public.creer_sous_bon_fournisseur(v_bon, gen_random_uuid(), v_choix);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Sous-bon créé après règlement intégral'; end if;
  v_reglement := jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1, 'montant', 100));
  execute 'set local role authenticated';
  perform public.rembourser_reglement_fournisseur(
    v_paiement_remboursable, gen_random_uuid(), 100, 'EXTERNE', null, 'VIREMENT', v_reglement
  );
  execute 'reset role';
  if (select payee from public.commandes_fournisseurs where id = v_bon) then
    raise exception 'Bon non rouvert après remboursement';
  end if;
  execute 'set local role authenticated';
  select public.creer_sous_bon_fournisseur(
    v_bon, gen_random_uuid(), jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 1))
  ) into v_info;
  execute 'reset role';
  v_sous2 := (v_info ->> 'id')::uuid;
  select id into strict v_ligne2
  from public.commandes_fournisseurs_lignes
  where commande_id = v_sous2;
  v_paiement_sous_bon := gen_random_uuid();
  v_reglement := jsonb_build_array(jsonb_build_object(
    'ligne_id', v_ligne2, 'quantite', 1, 'montant', 100
  ));
  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(
    v_sous2, v_paiement_sous_bon, 'PAIEMENT', 100,
    'EXTERNE', null, 'VIREMENT', v_reglement
  );
  execute 'reset role';
  if not (select payee from public.commandes_fournisseurs where id = v_sous2) then
    raise exception 'Le sous-bon payé directement doit être verrouillé';
  end if;
  v_bloque := false;
  begin
    update public.commandes_fournisseurs_lignes
    set prix_devise = 99 where id = v_ligne2;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'La ligne payée du sous-bon est modifiable'; end if;
  v_cle_retour := gen_random_uuid();
  execute 'set local role authenticated';
  perform public.retourner_reglement_fournisseur(v_paiement_sous_bon, v_cle_retour);
  execute 'reset role';
  if (select payee from public.commandes_fournisseurs where id = v_sous2) then
    raise exception 'Le sous-bon doit redevenir modifiable après le retour du règlement';
  end if;
end
$test$;