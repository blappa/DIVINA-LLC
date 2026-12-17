-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner public.employes%rowtype;
  v_manager public.employes%rowtype;
  v_article1 uuid;
  v_article2 uuid;
  v_commande uuid;
  v_ligne uuid;
  v_code1 text := 'TEST-' || gen_random_uuid()::text;
  v_code2 text := 'TEST-' || gen_random_uuid()::text;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select * into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner.auth_user_id::text, true);
  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code1, 'Article initial test', 1000, 500, 10)
  returning id into v_article1;
  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code2, 'Article ajoute test', 2000, 700, 10)
  returning id into v_article2;
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (v_code1, v_manager.id, 'Client test', 'Adresse test', 'A_VALIDER', 1000, 1000)
  returning id into v_commande;
  insert into public.commandes_vente_lignes (
    commande_id, article_id, code, produit, quantite, prix_unitaire, total
  ) values (v_commande, v_article1, v_code1, 'Article initial test', 1, 1000, 1000)
  returning id into v_ligne;
  perform set_config('test.owner_user', v_owner.auth_user_id::text, true);
  perform set_config('test.manager_user', v_manager.auth_user_id::text, true);
  perform set_config('test.manager_id', v_manager.id::text, true);
  perform set_config('test.commande', v_commande::text, true);
  perform set_config('test.ligne', v_ligne::text, true);
  perform set_config('test.code1', v_code1, true);
  perform set_config('test.code2', v_code2, true);
  perform set_config('test.other_user', coalesce((
    select auth_user_id::text from public.employes
    where actif and role in ('GESTIONNAIRE', 'VENDEUR')
      and id <> v_manager.id and auth_user_id is not null limit 1
  ), ''), true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_commande uuid := current_setting('test.commande')::uuid;
  v_manager uuid := current_setting('test.manager_id')::uuid;
  v_lignes jsonb := jsonb_build_array(jsonb_build_object(
    'code', current_setting('test.code2'), 'quantite', 2, 'prix_unitaire', 1800
  ));
  v_result jsonb;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  begin
    perform public.valider_commande_avec_modifications(v_commande, 50, v_lignes, array[v_manager]);
    raise exception 'Validation autorisee au gestionnaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  begin
    perform public.valider_commande_avec_modifications(v_commande, 50, v_lignes, array[]::uuid[]);
    raise exception 'Validation sans affectation acceptee';
  exception when invalid_parameter_value then null;
  end;
  if not exists (
    select 1 from public.commandes_vente_lignes
    where id = current_setting('test.ligne')::uuid
  ) or exists (
    select 1 from public.commandes_vente_lignes
    where commande_id = v_commande and code = current_setting('test.code2')
  ) then
    raise exception 'Echec non atomique';
  end if;

  v_result := public.valider_commande_avec_modifications(v_commande, 50, v_lignes, array[v_manager]);
  if v_result ->> 'statut' <> 'EN_ATTENTE' or (v_result ->> 'total')::integer <> 3650 then
    raise exception 'Validation ou total incorrect';
  end if;
  if exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_commande
  ) then
    raise exception 'La validation a proposé la commande automatiquement';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  perform public.proposer_commande_a_tous_livreurs(v_commande);
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_commande and statut = 'A_ACCEPTER'
      and livreur_id is null
  ) then
    raise exception 'L’envoi manuel aux livreurs a échoué';
  end if;
  if exists (select 1 from public.commandes_vente_lignes where id = current_setting('test.ligne')::uuid)
    or not exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = current_setting('test.code2')
        and quantite = 2 and prix_unitaire = 1800
    ) then
    raise exception 'Articles modifies incorrects';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.manager_user'), true);
  if not exists (
    select 1 from public.commandes_vente_modifications
    where commande_id = v_commande
      and avant -> 'lignes' -> 0 ->> 'code' = current_setting('test.code1')
      and apres -> 'lignes' -> 0 ->> 'code' = current_setting('test.code2')
  ) then
    raise exception 'Historique absent pour le createur';
  end if;
  begin
    insert into public.commandes_vente_modifications (
      commande_id, createur_id, acteur_id, acteur_nom, avant, apres
    ) values (v_commande, v_manager, v_manager, 'Test', '{}'::jsonb, '{}'::jsonb);
    raise exception 'Modification directe de historique autorisee';
  exception when insufficient_privilege then null;
  end;
  if current_setting('test.other_user') <> '' then
    perform set_config('request.jwt.claim.sub', current_setting('test.other_user'), true);
    if exists (select 1 from public.commandes_vente_modifications where commande_id = v_commande) then
      raise exception 'Historique accessible a un autre employe';
    end if;
  end if;
end
$test$;
reset role;
