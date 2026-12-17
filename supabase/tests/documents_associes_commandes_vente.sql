-- À exécuter dans une transaction annulée ; ces objets sont des métadonnées fictives.
set local storage.allow_delete_query = 'true';
do $test$
declare
  v_owner_auth uuid := gen_random_uuid();
  v_gest_auth uuid := gen_random_uuid();
  v_vendeur_auth uuid := gen_random_uuid();
  v_owner uuid := gen_random_uuid();
  v_gest uuid := gen_random_uuid();
  v_vendeur uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_commande uuid := gen_random_uuid();
  v_nom text := v_commande::text || '/preuve';
  v_nombre integer;
  v_type text;
begin
  insert into auth.users(id) values (v_owner_auth), (v_gest_auth), (v_vendeur_auth);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-DOC-' || v_groupe::text);
  insert into public.employes(id, prenom, nom, role, groupe_id, auth_user_id)
  values
    (v_owner, 'Test', 'Proprietaire', 'PROPRIETAIRE', null, v_owner_auth),
    (v_gest, 'Test', 'Gestionnaire', 'GESTIONNAIRE', v_groupe, v_gest_auth),
    (v_vendeur, 'Test', 'Vendeur', 'VENDEUR', v_groupe, v_vendeur_auth);
  insert into public.commandes_vente(id, reference, cree_par, client, adresse_livraison, statut)
  values (v_commande, 'TEST-DOC-' || v_commande::text, v_vendeur, 'Test', 'Test', 'EN_ATTENTE');

  perform set_config('request.jwt.claim.sub', v_vendeur_auth::text, true);
  set local role authenticated;
  insert into storage.objects(bucket_id, name, user_metadata)
  values ('preuves-paiement-commandes', v_nom, '{"type_document":"facture"}'::jsonb);
  select type_document into v_type from public.document_associe_commande(v_commande);
  if v_type is distinct from 'facture' then raise exception 'Type du document incorrect'; end if;
  begin
    insert into storage.objects(bucket_id, name, user_metadata)
    values ('preuves-paiement-commandes', v_nom, '{"type_document":"autre"}'::jsonb);
    raise exception 'Un second document a été accepté';
  exception when unique_violation then null;
  end;
  delete from storage.objects where bucket_id = 'preuves-paiement-commandes' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 0 then raise exception 'Suppression autorisée au vendeur'; end if;

  perform set_config('request.jwt.claim.sub', v_gest_auth::text, true);
  select type_document into v_type from public.document_associe_commande(v_commande);
  if v_type is distinct from 'facture' then raise exception 'Lecture refusée au gestionnaire'; end if;
  delete from storage.objects where bucket_id = 'preuves-paiement-commandes' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 0 then raise exception 'Suppression autorisée au gestionnaire'; end if;

  perform set_config('request.jwt.claim.sub', v_owner_auth::text, true);
  delete from storage.objects where bucket_id = 'preuves-paiement-commandes' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 1 then raise exception 'Suppression refusée au propriétaire'; end if;
  insert into storage.objects(bucket_id, name) values ('preuves-paiement-commandes', v_nom);
  select type_document into v_type from public.document_associe_commande(v_commande);
  if v_type is distinct from 'paiement' then raise exception 'Ancienne preuve non reconnue'; end if;
  delete from storage.objects where bucket_id = 'preuves-paiement-commandes' and name = v_nom;
  begin
    insert into storage.objects(bucket_id, name, user_metadata)
    values ('preuves-paiement-commandes', v_nom, '{"type_document":"invalide"}'::jsonb);
    raise exception 'Type invalide accepté';
  exception when insufficient_privilege then null;
  end;
  reset role;
end
$test$;
