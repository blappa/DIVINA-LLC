-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_disponible text := 'TEST-CAISSE-OK-' || gen_random_uuid();
  v_epuise text := 'TEST-CAISSE-VIDE-' || gen_random_uuid();
  v_archive text := 'TEST-CAISSE-ARCHIVE-' || gen_random_uuid();
begin
  insert into auth.users(id) values (v_owner), (v_vendeur);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner),
           ('Test', 'Vendeur', 'VENDEUR', v_vendeur);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, actif, supprime_definitivement)
    values (v_disponible, 'Test disponible', 100, 50, 5, true, false),
           (v_epuise, 'Test epuise', 100, 50, 0, true, false),
           (v_archive, 'Test archive', 100, 50, 0, false, true);
  update public.parametres_ventes_directes set autorisees = true where id;
  perform set_config('test.caisse_owner', v_owner::text, true);
  perform set_config('test.caisse_vendeur', v_vendeur::text, true);
  perform set_config('test.caisse_disponible', v_disponible, true);
  perform set_config('test.caisse_epuise', v_epuise, true);
  perform set_config('test.caisse_archive', v_archive, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_resultat jsonb;
  v_lignes jsonb;
  v_commande uuid;
  v_vendeur_id uuid;
  v_ligne uuid;
  v_version timestamptz;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.caisse_vendeur'), true);
  v_vendeur_id := public.current_employe_id();
  if not exists (
    select 1 from public.rechercher_article_scan_vente(current_setting('test.caisse_archive'))
    where actif = false and supprime_definitivement = true
  ) then raise exception 'Article archivé introuvable au scan'; end if;
  v_lignes := jsonb_build_array(jsonb_build_object('code', current_setting('test.caisse_archive'), 'quantite', 1));
  begin
    perform public.creer_commande_avec_paiement('Test', '', 'Test', 0, v_lignes, '{}', null, null, '[]');
    raise exception 'Ajout sans confirmation accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  v_lignes := jsonb_build_array(jsonb_build_object('code', current_setting('test.caisse_archive'), 'quantite', 1, 'archive_confirme', true));
  v_resultat := public.creer_commande_avec_paiement('Test', '', 'Test', 0, v_lignes, '{}', null, null, '[]');
  if v_resultat ->> 'statut' <> 'A_VALIDER' then
    raise exception 'Article archivé non soumis à validation';
  end if;
  v_commande := (v_resultat ->> 'id')::uuid;
  begin
    perform public.get_statuts_articles_commande_vente(v_commande);
    raise exception 'Statuts accessibles au vendeur';
  exception when insufficient_privilege then null;
  end;
  v_lignes := jsonb_build_array(jsonb_build_object('code', current_setting('test.caisse_epuise'), 'quantite', 1));
  v_resultat := public.creer_commande_avec_paiement('Test', '', 'Test', 0, v_lignes, '{}', null, null, '[]');
  if v_resultat ->> 'statut' <> 'A_VALIDER' then
    raise exception 'Stock épuisé non soumis à validation';
  end if;
  v_lignes := jsonb_build_array(jsonb_build_object('code', current_setting('test.caisse_disponible'), 'quantite', 1));
  v_resultat := public.creer_commande_avec_paiement('Test', '', 'Test', 0, v_lignes, '{}', null, null, '[]');
  if v_resultat ->> 'statut' <> 'EN_ATTENTE' then
    raise exception 'Vente directe normale modifiée';
  end if;
  select updated_at into v_version from public.commandes_vente
    where id = (v_resultat ->> 'id')::uuid;
  begin
    perform public.modifier_commande_vente_en_attente(
      (v_resultat ->> 'id')::uuid, v_version, 'Test', '', 'Test', 0,
      jsonb_build_array(jsonb_build_object('code', current_setting('test.caisse_disponible'),
        'quantite', 6, 'prix_unitaire', 100))
    );
    raise exception 'Modification en rupture acceptée sans validation';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.caisse_owner'), true);
  if not exists (
    select 1 from public.get_statuts_articles_commande_vente(v_commande)
    where code = current_setting('test.caisse_archive') and quantite = 0 and not actif
  ) then raise exception 'Alerte propriétaire absente'; end if;
  select id into v_ligne from public.commandes_vente_lignes
  where commande_id = v_commande;
  v_resultat := public.valider_commande_avec_modifications(
    v_commande, 0,
    jsonb_build_array(jsonb_build_object('id', v_ligne, 'code', current_setting('test.caisse_archive'),
      'quantite', 1, 'prix_unitaire', 100)),
    array[v_vendeur_id]
  );
  if v_resultat ->> 'statut' <> 'EN_ATTENTE' then
    raise exception 'Validation de l’article archivé impossible';
  end if;
end
$test$;
reset role;

do $test$
begin
  if not exists (select 1 from public.articles
    where code = current_setting('test.caisse_archive') and not actif and supprime_definitivement) then
    raise exception 'L’article archivé a été réactivé par la vente';
  end if;
end
$test$;
