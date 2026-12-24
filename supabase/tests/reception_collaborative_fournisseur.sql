-- À exécuter uniquement sur une base de test.
begin;

do $test$
declare
  v_owner_auth uuid := gen_random_uuid();
  v_manager_auth uuid := gen_random_uuid();
  v_autre_auth uuid := gen_random_uuid();
  v_owner uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_fournisseur uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_ligne uuid := gen_random_uuid();
  v_article_code text := 'TEST-COLLAB-' || gen_random_uuid();
  v_code text;
  v_code_expire text;
  v_refuse boolean;
  v_donnees jsonb;
begin
  insert into auth.users(id) values (v_owner_auth), (v_manager_auth), (v_autre_auth);
  insert into public.groupes(id, label) values
    (v_groupe, 'TEST-' || v_groupe), (v_autre_groupe, 'TEST-' || v_autre_groupe);
  insert into public.employes(id, prenom, nom, role, actif, auth_user_id, groupe_id)
  values
    (v_owner, 'Marie', 'Kouam', 'PROPRIETAIRE', true, v_owner_auth, v_groupe),
    (gen_random_uuid(), 'Jean', 'Dupont', 'GESTIONNAIRE', true, v_manager_auth, v_groupe),
    (gen_random_uuid(), 'Autre', 'Groupe', 'GESTIONNAIRE', true, v_autre_auth, v_autre_groupe);
  perform set_config('request.jwt.claim.sub', v_owner_auth::text, true);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test collaboration', 'CAMEROUN');
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_article, v_article_code, 'Article collaboratif', 200, 100, 0, v_fournisseur);
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, groupe_id, devise, total, total_devise,
    reception_gestionnaire_autorisee
  ) values (v_bon, 'TEST-' || v_bon, v_fournisseur, v_owner, v_groupe, 'FCFA', 200, 200, true);
  insert into public.commandes_fournisseurs_lignes(
    id, commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
  ) values (v_ligne, v_bon, v_article, v_article_code, 'Article collaboratif', 2, 100, 100);

  execute 'set local role authenticated';
  perform public.enregistrer_reglement_fournisseur(
    v_bon, gen_random_uuid(), 'PAIEMENT', 200, 'EXTERNE', null, 'VIREMENT',
    jsonb_build_array(jsonb_build_object('ligne_id', v_ligne, 'quantite', 2, 'montant', 200))
  );
  perform public.marquer_ligne_fournisseur_livree(v_ligne);
  v_code := public.code_reception_fournisseur(v_bon);
  if v_code !~ '^[0-9]{4}$' or public.code_reception_fournisseur(v_bon) <> v_code then
    raise exception 'Code non stable ou invalide';
  end if;
  if has_function_privilege('anon', 'public.rejoindre_reception_fournisseur(text)', 'execute') then
    raise exception 'Jumelage anonyme autorisé';
  end if;
  v_code_expire := v_code;
  execute 'reset role';
  update public.commandes_fournisseurs set archive_le = now() where id = v_bon;
  update public.commandes_fournisseurs set archive_le = null where id = v_bon;
  execute 'set local role authenticated';
  if public.rejoindre_reception_fournisseur(v_code_expire) is not null then
    raise exception 'Ancien code utilisable après archivage';
  end if;
  v_code := public.code_reception_fournisseur(v_bon);
  if v_code = v_code_expire then raise exception 'Ancien code réutilisé'; end if;
  execute 'reset role';
  if not exists (
    select 1 from app_private.sessions_reception_fournisseur
    where code = v_code_expire and ferme_le is not null
  ) then raise exception 'Ancien code non réservé après réouverture'; end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_autre_auth::text, true);
  if public.rejoindre_reception_fournisseur(v_code) is not null then
    raise exception 'Jumelage intergroupe accepté';
  end if;
  v_refuse := false;
  begin
    perform public.receptionner_commande_fournisseur_ligne(v_bon, v_article_code, v_ligne);
  exception when insufficient_privilege then v_refuse := true;
  end;
  if not v_refuse then raise exception 'Scan intergroupe accepté'; end if;

  perform set_config('request.jwt.claim.sub', v_manager_auth::text, true);
  if public.rejoindre_reception_fournisseur(v_code) <> v_bon then
    raise exception 'Jumelage du gestionnaire refusé';
  end if;
  v_donnees := public.receptionner_commande_fournisseur_ligne(v_bon, v_article_code, v_ligne);
  if v_donnees ->> 'statut' <> 'PARTIELLE' then
    raise exception 'La réception partielle a été clôturée';
  end if;
  select l into v_donnees from public.get_lignes_bon_fournisseur_devise(v_bon) l;
  if v_donnees ->> 'dernier_scan_initiales' <> 'JD' or v_donnees ->> 'dernier_scan_le' is null then
    raise exception 'Attribution du scan incorrecte';
  end if;
  execute 'reset role';
  if not exists (
    select 1 from app_private.livraisons_lignes_fournisseurs where ligne_id = v_ligne
  ) then raise exception 'La réception a supprimé la livraison'; end if;
  v_refuse := false;
  begin
    update public.commandes_fournisseurs_lignes set prix_achat = 99 where id = v_ligne;
  exception when object_not_in_prerequisite_state then v_refuse := true;
  end;
  if not v_refuse then raise exception 'Modification du bon payé acceptée'; end if;
  v_refuse := false;
  begin
    update public.commandes_fournisseurs_lignes set dernier_scan_le = null where id = v_ligne;
  exception when object_not_in_prerequisite_state then v_refuse := true;
  end;
  if not v_refuse then raise exception 'Modification du dernier scan acceptée'; end if;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_owner_auth::text, true);
  v_donnees := public.receptionner_commande_fournisseur_ligne(v_bon, v_article_code, v_ligne);
  if v_donnees ->> 'statut' <> 'RECUE'
    or not exists (select 1 from public.commandes_fournisseurs
      where id = v_bon and statut = 'RECUE') then
    raise exception 'La réception complète n’a pas été clôturée';
  end if;
  if public.rejoindre_reception_fournisseur(v_code) is not null then
    raise exception 'Code toujours valide après clôture';
  end if;
  execute 'reset role';
end
$test$;

rollback;
