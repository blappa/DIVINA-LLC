-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_owner_user uuid := gen_random_uuid();
  v_manager_user uuid := gen_random_uuid();
  v_seller_user uuid := gen_random_uuid();
  v_owner uuid;
  v_manager uuid;
  v_seller uuid;
  v_a uuid;
  v_b uuid;
  v_c uuid;
  v_promo uuid;
begin
  insert into auth.users(id) values (v_owner_user), (v_manager_user), (v_seller_user);
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Proprietaire', 'PROPRIETAIRE', v_owner_user) returning id into v_owner;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Gestionnaire', 'GESTIONNAIRE', v_manager_user) returning id into v_manager;
  insert into public.employes(prenom, nom, role, auth_user_id)
    values ('Test', 'Vendeur', 'VENDEUR', v_seller_user) returning id into v_seller;
  insert into public.ventes_directes_exclusions(employe_id) values (v_seller);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-A-' || gen_random_uuid(), 'Test A', 1000, 100, 20) returning id into v_a;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-B-' || gen_random_uuid(), 'Test B', 1000, 100, 20) returning id into v_b;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-C-' || gen_random_uuid(), 'Test C', 1000, 100, 20) returning id into v_c;
  perform set_config('test.owner_user', v_owner_user::text, true);
  perform set_config('test.manager_user', v_manager_user::text, true);
  perform set_config('test.manager', v_manager::text, true);
  perform set_config('test.seller_user', v_seller_user::text, true);
  perform set_config('test.article_a', v_a::text, true);
  perform set_config('test.article_b', v_b::text, true);
  perform set_config('test.article_c', v_c::text, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  a uuid := current_setting('test.article_a')::uuid;
  b uuid := current_setting('test.article_b')::uuid;
  c uuid := current_setting('test.article_c')::uuid;
  v_promo uuid;
  v_global numeric;
  v_code_a text;
  v_code_b text;
  v_resultat jsonb;
  v_commande uuid;
  v_version timestamptz;
  v_attendu integer;
  v_vente jsonb;
  v_commande_vendeur uuid;
  v_ligne_vendeur uuid;
  v_prix_vendeur integer;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  select coalesce(max(remise_pourcentage), 0) into v_global from public.promotions
  where article_id is null and actif and (debut is null or debut <= now())
    and (fin is null or fin > now());
  perform public.enregistrer_promotion_articles(null, array[]::uuid[], 'Test globale',
    null, 10, null, null, true);
  v_global := greatest(v_global, 10);
  v_promo := public.enregistrer_promotion_articles(null, array[a,b], 'Test groupe',
    null, 20, now() - interval '1 day', now() + interval '1 day', true);
  if (select count(*) from public.promotion_articles where promotion_id = v_promo) <> 2 then
    raise exception 'La sélection multiple n’a pas été conservée';
  end if;
  perform public.enregistrer_promotion_articles(null, array[b], 'Test meilleure',
    null, 30, null, null, true);
  perform public.enregistrer_promotion_articles(null, array[c], 'Test expirée',
    null, 90, now() - interval '2 days', now() - interval '1 day', true);
  if not exists (
    select 1 from public.get_remises_articles() r join public.articles a1 on a1.code = r.code
    where a1.id = a and r.remise = greatest(v_global, 20)
  ) or not exists (
    select 1 from public.get_remises_articles() r join public.articles a1 on a1.code = r.code
    where a1.id = b and r.remise = greatest(v_global, 30)
  ) or coalesce((
    select r.remise from public.get_remises_articles() r join public.articles a1 on a1.code = r.code
    where a1.id = c), 0) <> v_global then
    raise exception 'Remises actives ou meilleure remise incorrectes';
  end if;
  select code into v_code_a from public.articles where id = a;
  select code into v_code_b from public.articles where id = b;
  v_attendu := round(700::numeric * (100 - greatest(v_global, 20)) / 100)::integer;
  v_resultat := public.creer_commande_avec_paiement(
    'Client test', null, 'Adresse test', 200,
    jsonb_build_array(jsonb_build_object('code', v_code_a, 'quantite', 2, 'prix_unitaire', 700)),
    array[current_setting('test.manager')::uuid], 'ESPECES', null, '[]'::jsonb
  );
  v_commande := (v_resultat ->> 'id')::uuid;
  if (v_resultat ->> 'montant_marchandise')::integer <> v_attendu * 2
    or (v_resultat ->> 'total')::integer <> v_attendu * 2 + 200
    or not exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = v_code_a and prix_unitaire = v_attendu) then
    raise exception 'Remise non appliquée au prix modifié par le propriétaire';
  end if;
  v_vente := public.enregistrer_vente(v_code_a, 1, 'Client test');
  if (v_vente ->> 'total')::integer <>
      round(1000::numeric * (100 - greatest(v_global, 20)) / 100)::integer then
    raise exception 'Remise non appliquée à la vente directe';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.seller_user'), true);
  if not exists (
    select 1 from public.get_remises_articles() r join public.articles a1 on a1.code = r.code
    where a1.id = a and r.remise = greatest(v_global, 20)
  ) then
    raise exception 'Remise inaccessible au vendeur';
  end if;
  v_resultat := public.creer_commande_avec_paiement(
    'Client vendeur', null, 'Adresse test', 0,
    jsonb_build_array(jsonb_build_object('code', v_code_a, 'quantite', 1, 'prix_unitaire', 1)),
    array[]::uuid[], null, null, '[]'::jsonb
  );
  v_commande_vendeur := (v_resultat ->> 'id')::uuid;
  v_prix_vendeur := round(1000::numeric * (100 - greatest(v_global, 20)) / 100)::integer;
  select id into v_ligne_vendeur from public.commandes_vente_lignes
  where commande_id = v_commande_vendeur and prix_unitaire = v_prix_vendeur;
  if v_ligne_vendeur is null then
    raise exception 'Prix ou remise vendeur incorrects';
  end if;
  v_resultat := public.creer_commande_avec_paiement(
    'Client vendeur', null, 'Adresse test', 50,
    jsonb_build_array(jsonb_build_object(
      'code', v_code_a, 'quantite', 2, 'prix_recu_client', 700
    )),
    array[]::uuid[], null, null, '[]'::jsonb
  );
  v_attendu := round(700::numeric * (100 - greatest(v_global, 20)) / 100)::integer;
  if (v_resultat ->> 'montant_marchandise')::integer <> v_attendu * 2
    or (v_resultat ->> 'total')::integer <> v_attendu * 2 + 50
    or not exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = (v_resultat ->> 'id')::uuid
        and prix_propose = 700 and prix_recu_client = v_attendu
    ) then
    raise exception 'Remise non appliquée au prix saisi par le vendeur';
  end if;
  begin
    perform public.enregistrer_promotion_articles(null, array[a], 'Interdit',
      null, 10, null, null, true);
    raise exception 'Création autorisée au vendeur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  update public.promotions set actif = false where id = v_promo;
  perform public.valider_commande_avec_paiement(
    v_commande_vendeur, 0,
    jsonb_build_array(
      jsonb_build_object('id', v_ligne_vendeur, 'code', v_code_a,
        'quantite', 1, 'prix_unitaire', v_prix_vendeur),
      jsonb_build_object('code', v_code_b, 'quantite', 1, 'prix_unitaire', 700)
    ),
    array[current_setting('test.manager')::uuid], 'ESPECES'
  );
  if not exists (select 1 from public.commandes_vente_lignes
      where id = v_ligne_vendeur and prix_unitaire = v_prix_vendeur)
    or not exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande_vendeur and code = v_code_b
        and prix_unitaire = round(700::numeric * (100 - greatest(v_global, 30)) / 100)::integer) then
    raise exception 'Prix historique ou nouvelle ligne de validation incorrects';
  end if;
  select updated_at into v_version from public.commandes_vente where id = v_commande;
  perform public.modifier_commande_vente_en_attente(
    v_commande, v_version, 'Client modifié', null, 'Adresse test', 200,
    jsonb_build_array(
      jsonb_build_object('code', v_code_a, 'quantite', 2, 'prix_unitaire', v_attendu),
      jsonb_build_object('code', v_code_b, 'quantite', 1, 'prix_unitaire', 700)
    )
  );
  if not exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = v_code_a and prix_unitaire = v_attendu)
    or not exists (select 1 from public.commandes_vente_lignes
      where commande_id = v_commande and code = v_code_b
        and prix_unitaire = round(700::numeric * (100 - greatest(v_global, 30)) / 100)::integer)
    or not exists (select 1 from public.commandes_vente
      where id = v_commande and total = v_attendu * 2 + 200 +
        round(700::numeric * (100 - greatest(v_global, 30)) / 100)::integer) then
    raise exception 'Les prix historiques ou de nouveaux articles sont incorrects';
  end if;
  perform public.enregistrer_promotion_articles(v_promo, array[b,c], 'Test groupe',
    null, 20, null, null, true);
  if exists (select 1 from public.promotion_articles where promotion_id = v_promo and article_id = a)
    or (select count(*) from public.promotion_articles where promotion_id = v_promo) <> 2 then
    raise exception 'Modification de la sélection incorrecte';
  end if;
  if has_function_privilege('anon', 'public.get_remises_articles()', 'execute') then
    raise exception 'Remises accessibles aux anonymes';
  end if;
end
$test$;
reset role;

do $suppression_article$
declare
  v_a uuid;
  v_b uuid;
  v_c uuid;
  v_promo uuid;
begin
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-DELETE-' || gen_random_uuid(), 'Test suppression A', 100, 50, 1)
    returning id into v_a;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-DELETE-' || gen_random_uuid(), 'Test suppression B', 100, 50, 1)
    returning id into v_b;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
    values ('PROMO-DELETE-' || gen_random_uuid(), 'Test suppression C', 100, 50, 1)
    returning id into v_c;
  perform set_config('request.jwt.claim.sub', current_setting('test.owner_user'), true);
  v_promo := public.enregistrer_promotion_articles(null, array[v_a, v_b, v_c],
    'Test suppression', null, 20, null, null, true);
  delete from public.articles where id = v_a;
  if (select count(*) from public.promotion_articles where promotion_id = v_promo) <> 2
    or not exists (select 1 from public.promotion_articles where promotion_id = v_promo and article_id = v_b)
    or not exists (select 1 from public.promotion_articles where promotion_id = v_promo and article_id = v_c)
    or (select article_id from public.promotions where id = v_promo) not in (v_b, v_c) then
    raise exception 'La suppression du premier article a affecté la promotion groupée';
  end if;
  delete from public.articles where id = v_b;
  if (select article_id from public.promotions where id = v_promo) <> v_c
    or (select count(*) from public.promotion_articles where promotion_id = v_promo) <> 1 then
    raise exception 'La promotion du dernier article restant a été perdue';
  end if;
  delete from public.articles where id = v_c;
  if exists (select 1 from public.promotions where id = v_promo) then
    raise exception 'La promotion du dernier article supprimé a été conservée';
  end if;
end
$suppression_article$;
