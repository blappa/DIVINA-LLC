-- À exécuter dans une transaction qui sera annulée.
-- Les objets ci-dessous sont des métadonnées fictives, sans fichier associé.
set local storage.allow_delete_query = 'true';
do $test$
declare
  v_owner_auth uuid;
  v_owner uuid;
  v_gest_auth uuid;
  v_vendeur_auth uuid;
  v_fournisseur uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_groupe uuid;
  v_nom text;
  v_nombre integer;
begin
  select auth_user_id, id into v_owner_auth, v_owner
  from public.employes where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  select auth_user_id into v_gest_auth
  from public.employes where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  select auth_user_id into v_vendeur_auth
  from public.employes where role = 'VENDEUR' and actif and auth_user_id is not null limit 1;
  select id into v_groupe from public.groupes limit 1;
  if v_owner_auth is null or v_gest_auth is null or v_vendeur_auth is null or v_groupe is null then
    raise exception 'Profils ou groupe de test indisponibles';
  end if;
  if not exists (
    select 1 from storage.buckets where id = 'recus-bons-fournisseurs'
      and not public and file_size_limit = 6291456
  ) then raise exception 'Le stockage des reçus doit être privé et limité'; end if;
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test reçu fournisseur', 'CAMEROUN');
  insert into public.commandes_fournisseurs(id, reference, fournisseur_id, cree_par, groupe_id)
  values (v_bon, 'TEST-RECU-' || v_bon::text, v_fournisseur, v_owner, v_groupe);
  v_nom := v_bon::text || '/recu-test.pdf';
  perform set_config('request.jwt.claim.sub', v_owner_auth::text, true);
  set local role authenticated;
  insert into storage.objects(bucket_id, name) values ('recus-bons-fournisseurs', v_nom);
  select count(*) into v_nombre from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  if v_nombre <> 1 then raise exception 'Le propriétaire ne peut pas consulter le reçu'; end if;
  begin
    insert into storage.objects(bucket_id, name)
    values ('recus-bons-fournisseurs', gen_random_uuid()::text || '/recu-test.pdf');
    raise exception 'Un reçu sans commande a été accepté';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_gest_auth::text, true);
  select count(*) into v_nombre from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  if v_nombre <> 0 then raise exception 'Le reçu est visible au gestionnaire'; end if;
  begin
    insert into storage.objects(bucket_id, name)
    values ('recus-bons-fournisseurs', v_bon::text || '/recu-interdit.pdf');
    raise exception 'Import autorisé au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  delete from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 0 then raise exception 'Suppression autorisée au gestionnaire'; end if;
  perform set_config('request.jwt.claim.sub', v_vendeur_auth::text, true);
  select count(*) into v_nombre from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  if v_nombre <> 0 then raise exception 'Le reçu est visible au vendeur'; end if;
  begin
    insert into storage.objects(bucket_id, name)
    values ('recus-bons-fournisseurs', v_bon::text || '/recu-vendeur.pdf');
    raise exception 'Import autorisé au vendeur';
  exception when insufficient_privilege then null;
  end;
  delete from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 0 then raise exception 'Suppression autorisée au vendeur'; end if;
  perform set_config('request.jwt.claim.sub', v_owner_auth::text, true);
  delete from storage.objects
  where bucket_id = 'recus-bons-fournisseurs' and name = v_nom;
  get diagnostics v_nombre = row_count;
  if v_nombre <> 1 then raise exception 'Suppression refusée au propriétaire'; end if;
  reset role;
end
$test$;
