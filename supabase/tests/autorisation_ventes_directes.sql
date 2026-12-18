begin;

insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2301'),
  ('e53d63e1-1386-4593-bbf1-c9419bec2302'),
  ('e53d63e1-1386-4593-bbf1-c9419bec2303');
insert into public.employes (id, prenom, nom, role, auth_user_id, actif) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2311', 'Test', 'Proprietaire', 'PROPRIETAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2301', true),
  ('e53d63e1-1386-4593-bbf1-c9419bec2312', 'Test', 'Vendeur', 'VENDEUR',
   'e53d63e1-1386-4593-bbf1-c9419bec2302', true),
  ('e53d63e1-1386-4593-bbf1-c9419bec2313', 'Test', 'Gestionnaire', 'GESTIONNAIRE',
   'e53d63e1-1386-4593-bbf1-c9419bec2303', true);
insert into public.articles (id, code, nom, prix_vente, quantite) values
  ('e53d63e1-1386-4593-bbf1-c9419bec2321', 'TEST-VENTE-DIRECTE', 'Test', 100, 10);

set local role authenticated;
do $test$
declare
  v_commande jsonb;
  v_avant uuid;
  v_directe uuid;
  v_a_livrer uuid;
  v_brouillon jsonb;
  v_donnees jsonb;
  v_nombre integer;
  v_lignes jsonb := '[{"code":"TEST-VENTE-DIRECTE","quantite":1}]';
begin
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2302', true);
  update public.parametres_ventes_directes set autorisees = true where id;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 0 then raise exception 'Un vendeur peut modifier les paramètres'; end if;
  begin
    insert into public.ventes_directes_exclusions (employe_id)
    values ('e53d63e1-1386-4593-bbf1-c9419bec2312');
    raise exception 'Un vendeur peut modifier les exclusions';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.creer_commande_vente('Vendeur', '612345678', 'Adresse', 0, v_lignes, '{}'::uuid[]);
    raise exception 'Un vendeur peut renseigner le téléphone';
  exception when insufficient_privilege then null;
  end;
  v_commande := public.creer_commande_vente('Avant', '', 'Adresse', 20, v_lignes, '{}'::uuid[]);
  if v_commande ->> 'statut' <> 'A_VALIDER' then
    raise exception 'La validation doit être obligatoire par défaut';
  end if;
  v_avant := (v_commande ->> 'id')::uuid;

  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  update public.parametres_ventes_directes set autorisees = true where id;
  insert into public.ventes_directes_exclusions (employe_id)
  values ('e53d63e1-1386-4593-bbf1-c9419bec2313');
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2302', true);
  v_commande := public.creer_commande_vente('Directe', '', 'Adresse', 20, v_lignes, '{}'::uuid[]);
  if v_commande ->> 'statut' <> 'EN_ATTENTE' or (v_commande ->> 'total')::integer <> 120 then
    raise exception 'Vente directe ou total incorrect : %', v_commande;
  end if;
  v_directe := (v_commande ->> 'id')::uuid;
  v_donnees := jsonb_build_object(
    'client', 'Brouillon', 'telephone', '', 'adresse', 'Adresse',
    'frais_livraison', 0, 'assignees', '[]'::jsonb,
    'lignes', v_lignes, 'selection_client_confirmee', false
  );
  v_brouillon := public.sauver_brouillon_vente(null, null, v_donnees);
  insert into storage.objects (bucket_id, name) values
    ('brouillons-vente', (v_brouillon ->> 'id') || '/offre.jpg'),
    ('brouillons-vente', (v_brouillon ->> 'id') || '/retour.jpg');
  v_donnees := jsonb_set(v_donnees, '{selection_client_confirmee}', 'true');
  v_donnees := jsonb_set(v_donnees, '{lignes,0,photo_proposition}',
    to_jsonb((v_brouillon ->> 'id') || '/offre.jpg'), true);
  v_donnees := jsonb_set(v_donnees, '{lignes,0,photo_selection_client}',
    to_jsonb((v_brouillon ->> 'id') || '/retour.jpg'), true);
  v_brouillon := public.sauver_brouillon_vente((v_brouillon ->> 'id')::uuid, 1, v_donnees);
  v_commande := public.soumettre_brouillon_vente((v_brouillon ->> 'id')::uuid, 2);
  if v_commande ->> 'statut' <> 'EN_ATTENTE' then
    raise exception 'La soumission du brouillon ne respecte pas les ventes directes';
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  if not exists (select 1 from public.commandes_vente_assignees
    where commande_id = v_directe and employe_id = 'e53d63e1-1386-4593-bbf1-c9419bec2312') then
    raise exception 'Le créateur ne suit pas la commande';
  end if;
  if not exists (select 1 from public.livraisons_commandes_vente where commande_id = v_directe)
    or exists (select 1 from public.notifications_commandes_vente
      where commande_vente_id = v_directe and type = 'COMMANDE_A_VALIDER') then
    raise exception 'Livraison ou notifications incorrectes';
  end if;
  if not exists (select 1 from public.commandes_vente where id = v_avant and statut = 'A_VALIDER') then
    raise exception 'Une ancienne commande a été modifiée';
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2303', true);
  v_commande := public.creer_commande_vente('Exclue', '', 'Adresse', 0, v_lignes, '{}'::uuid[]);
  if v_commande ->> 'statut' <> 'A_VALIDER' then raise exception 'Exception ignorée'; end if;
  if public.peut_livrer_directement(v_directe) then
    raise exception 'Un gestionnaire exclu peut livrer directement';
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  delete from public.ventes_directes_exclusions
  where employe_id = 'e53d63e1-1386-4593-bbf1-c9419bec2313';
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2303', true);
  v_commande := public.creer_commande_vente('Gestionnaire', '612345678', 'Adresse', 0, v_lignes, '{}'::uuid[]);
  if v_commande ->> 'statut' <> 'EN_ATTENTE' then raise exception 'Exception non levée'; end if;
  v_a_livrer := (v_commande ->> 'id')::uuid;
  if public.get_facture_commande_vente(v_a_livrer) -> 'commande' ->> 'client_telephone' is not null then
    raise exception 'Le contact ne doit pas être automatiquement autorisé';
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  if public.get_facture_commande_vente(v_a_livrer) -> 'commande' ->> 'client_telephone'
    is distinct from '612345678' then
    raise exception 'Le numéro saisi par le gestionnaire n’a pas été conservé';
  end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2303', true);
  if not public.peut_livrer_directement(v_a_livrer) then
    raise exception 'Gestionnaire autorisé ne peut pas livrer directement';
  end if;
  begin
    perform public.confirmer_livraison_directe(v_a_livrer, 'INVALIDE');
    raise exception 'Paiement invalide accepté';
  exception when invalid_parameter_value then null;
  end;
  if not public.peut_livrer_directement(v_a_livrer) then
    raise exception 'Une erreur de paiement a supprimé l’offre de livraison';
  end if;
  perform public.confirmer_livraison_directe(v_a_livrer, 'ESPECES');
  if not exists (select 1 from public.commandes_vente where id = v_a_livrer and statut = 'LIVREE') then
    raise exception 'Commande directement livrée non clôturée';
  end if;
  v_commande := public.creer_commande_vente('Acceptée', '', 'Adresse', 0, v_lignes, '{}'::uuid[]);
  v_a_livrer := (v_commande ->> 'id')::uuid;
  perform public.accepter_livraison_commande_vente(v_a_livrer);
  if public.peut_livrer_directement(v_a_livrer) then
    raise exception 'Livraison déjà acceptée disponible en livraison directe';
  end if;
  begin
    perform public.confirmer_livraison_directe(v_a_livrer, 'ESPECES');
    raise exception 'Livraison déjà acceptée confirmée directement';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  update public.parametres_ventes_directes set autorisees = false where id;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2302', true);
  if public.peut_livrer_directement(v_directe) then
    raise exception 'Livraison directe possible après désactivation';
  end if;
  v_commande := public.creer_commande_vente('Désactivée', '', 'Adresse', 0, v_lignes, '{}'::uuid[]);
  if v_commande ->> 'statut' <> 'A_VALIDER' then raise exception 'Désactivation ignorée'; end if;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec2301', true);
  if not public.peut_livrer_directement(v_directe) then
    raise exception 'Propriétaire ne peut pas livrer directement';
  end if;
  perform public.confirmer_livraison_directe(v_directe, 'MOMO');
  if (select quantite from public.articles where id = 'e53d63e1-1386-4593-bbf1-c9419bec2321') <> 8 then
    raise exception 'Stock non décrémenté pour les deux ventes';
  end if;
end
$test$;
rollback;
