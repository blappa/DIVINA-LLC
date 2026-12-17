-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_fournisseur uuid;
  v_article uuid;
  v_bon uuid;
  v_code text := 'TEST-RECEPTION-DROITS-' || gen_random_uuid();
begin
  insert into auth.users(id) values (v_owner), (v_manager);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner),
           ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.fournisseurs(nom, localisation)
    values ('Test reception ' || gen_random_uuid(), 'CAMEROUN') returning id into v_fournisseur;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
    values (v_code, 'Test reception', 100, 50, 0, v_fournisseur) returning id into v_article;
  insert into public.commandes_fournisseurs(reference, fournisseur_id, statut)
    values ('TEST-' || gen_random_uuid(), v_fournisseur, 'EN_ATTENTE') returning id into v_bon;
  insert into public.commandes_fournisseurs_lignes(commande_id, article_id, code, produit, qte_commandee, prix_achat)
    values (v_bon, v_article, v_code, 'Test reception', 2, 50);
  perform set_config('test.reception_owner', v_owner::text, true);
  perform set_config('test.reception_manager', v_manager::text, true);
  perform set_config('test.reception_bon', v_bon::text, true);
  perform set_config('test.reception_code', v_code, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_bon uuid := current_setting('test.reception_bon')::uuid;
  v_code text := current_setting('test.reception_code');
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  if public.verifier_acces_reception_fournisseur(v_bon) then
    raise exception 'La réception impayée est autorisée';
  end if;
  if exists (
    select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text
  ) or exists (select 1 from public.get_lignes_bon_fournisseur_devise(v_bon)) then
    raise exception 'Le gestionnaire voit un bon non autorisé';
  end if;
  begin
    perform public.receptionner_ligne_commande(v_bon, v_code);
    raise exception 'Réception interdite acceptée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.definir_acces_reception_fournisseur(v_bon, true);
    raise exception 'Modification de l’autorisation par le gestionnaire acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  perform public.definir_acces_reception_fournisseur(v_bon, true);
  begin
    perform public.receptionner_ligne_commande(v_bon, v_code);
    raise exception 'Réception du bon impayé acceptée pour le propriétaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.terminer_reception_commande(v_bon, true);
    raise exception 'Finalisation du bon impayé acceptée pour le propriétaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  if not exists (
    select 1 from public.get_bons_fournisseurs_devise() b
    where b ->> 'id' = v_bon::text
      and (b ->> 'payee')::boolean = false
      and (b ->> 'reception_gestionnaire_autorisee')::boolean
  ) then
    raise exception 'Le gestionnaire ne voit pas le bon qui lui est autorisé';
  end if;
  if public.verifier_acces_reception_fournisseur(v_bon)
    or exists (select 1 from public.get_lignes_bon_fournisseur_devise(v_bon)) then
    raise exception 'La réception ou la fiche d’un bon impayé est accessible';
  end if;
  begin
    perform public.receptionner_ligne_commande(v_bon, v_code);
    raise exception 'Réception d’un bon impayé acceptée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.terminer_reception_commande(v_bon, true);
    raise exception 'Finalisation du bon impayé acceptée pour le gestionnaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  perform public.marquer_bon_fournisseur_paye(v_bon);
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  if not public.verifier_acces_reception_fournisseur(v_bon) then
    raise exception 'Autorisation active non visible';
  end if;
  if not exists (select 1 from public.get_lignes_bon_fournisseur_devise(v_bon)) then
    raise exception 'La fiche du bon payé et autorisé est inaccessible';
  end if;
  perform public.receptionner_ligne_commande(v_bon, v_code);
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  perform public.definir_acces_reception_fournisseur(v_bon, false);
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  begin
    perform public.receptionner_ligne_commande(v_bon, v_code);
    raise exception 'Réception après révocation acceptée';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.terminer_reception_commande(v_bon, true);
    raise exception 'Finalisation après révocation acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  perform public.receptionner_ligne_commande(v_bon, v_code);
  perform public.terminer_reception_commande(v_bon, false);
end
$test$;
reset role;
