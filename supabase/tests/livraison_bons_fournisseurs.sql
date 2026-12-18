-- À exécuter uniquement sur une base de test.
begin;

do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article1 uuid := gen_random_uuid();
  v_article2 uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_ligne1 uuid := gen_random_uuid();
  v_ligne2 uuid := gen_random_uuid();
  v_paiement uuid := gen_random_uuid();
  v_code1 text := 'TEST-LIVRAISON-' || gen_random_uuid()::text;
  v_code2 text := 'TEST-LIVRAISON-' || gen_random_uuid()::text;
  v_bloque boolean;
  v_bon_json jsonb;
begin
  select auth_user_id, id into v_auth, v_owner
  from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null
  limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.fournisseurs(id, nom, localisation) values (v_fournisseur, 'Test livraison', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values
    (v_article1, v_code1, 'Article livré', 200, 100, 0, v_fournisseur),
    (v_article2, v_code2, 'Article en attente', 200, 100, 0, v_fournisseur);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, devise, total, total_devise,
    reception_gestionnaire_autorisee, date_prevue
  ) values (v_bon, 'TEST-' || v_bon::text, v_fournisseur, v_owner, v_groupe, 'FCFA', 400, 400, true,
    (now() at time zone 'Africa/Douala')::date);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values
    (v_ligne1, v_bon, v_article1, v_code1, 'Article livré', 2, 100, 100),
    (v_ligne2, v_bon, v_article2, v_code2, 'Article en attente', 2, 100, 100);

  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(
    v_bon, v_paiement, 'PAIEMENT', 200, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne1, 'quantite', 2, 'montant', 200))
  );
  v_bloque := false;
  begin
    perform public.receptionner_commande_fournisseur_ligne(v_bon, v_code1, v_ligne1);
  exception when insufficient_privilege then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Réception autorisée avant livraison'; end if;
  v_bloque := false;
  begin
    perform public.marquer_ligne_fournisseur_livree(v_ligne2);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Livraison autorisée pour une ligne impayée'; end if;
  perform public.marquer_ligne_fournisseur_livree(v_ligne1);
  select b into strict v_bon_json from public.get_bons_fournisseurs_devise() b
  where b ->> 'id' = v_bon::text;
  if v_bon_json ->> 'livraison_partielle' is distinct from 'true'
    or v_bon_json ->> 'ligne_livree' is distinct from 'true' then
    raise exception 'Statut de livraison partielle incorrect';
  end if;
  execute 'reset role';
  v_bloque := false;
  begin
    update public.commandes_fournisseurs_lignes set qte_commandee = 3 where id = v_ligne1;
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Ligne entièrement payée modifiable'; end if;
  execute 'set local role authenticated';
  begin
    perform public.enregistrer_reglement_fournisseur(
      v_bon, gen_random_uuid(), 'PAIEMENT', 200, 'EXTERNE', null, 'VIREMENT',
      jsonb_build_array(jsonb_build_object('ligne_id', v_ligne2, 'quantite', 2, 'montant', 200))
    );
    perform public.marquer_ligne_fournisseur_livree(v_ligne2);
    perform public.repousser_bon_fournisseur(v_bon, (now() at time zone 'Africa/Douala')::date + 1);
    select b into strict v_bon_json from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text;
    if v_bon_json ->> 'livraison_reportee' is distinct from 'true'
      or v_bon_json ->> 'livraison_complete' is distinct from 'true'
      or public.verifier_acces_reception_fournisseur(v_bon) is distinct from true then
      raise exception 'Report incorrect ou livraison existante perdue';
    end if;
    perform public.confirmer_livraison_fournisseur_reportee(v_bon);
    select b into strict v_bon_json from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text;
    if v_bon_json ->> 'livraison_reportee' is distinct from 'false'
      or v_bon_json ->> 'livraison_complete' is distinct from 'true' then
      raise exception 'Confirmation incorrecte';
    end if;
    perform public.repousser_bon_fournisseur(v_bon, (now() at time zone 'Africa/Douala')::date + 2);
    select b into strict v_bon_json from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text;
    if v_bon_json ->> 'livraison_reportee' is distinct from 'true' then
      raise exception 'Le second report doit recommencer le cycle';
    end if;
    raise sqlstate 'P1234' using message = 'Annulation du scénario de report';
  exception when sqlstate 'P1234' then null;
  end;
  perform public.receptionner_commande_fournisseur_ligne(v_bon, v_code1, v_ligne1);
  v_bloque := false;
  begin
    perform public.terminer_reception_commande(v_bon, true);
  exception when object_not_in_prerequisite_state then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Clôture autorisée avec une ligne non livrée'; end if;
  execute 'reset role';
end
$test$;

rollback;
