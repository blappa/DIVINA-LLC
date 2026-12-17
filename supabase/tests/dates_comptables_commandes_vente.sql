-- À exécuter avec la migration dans une transaction annulée.
do $test$
declare
  v_owner uuid;
  v_user uuid;
  v_assigne uuid;
  v_article uuid;
  v_commande uuid;
  v_code text := 'TEST-DATE-' || gen_random_uuid()::text;
  v_date timestamptz := '2026-12-10 12:00:00+00';
  v_resultat jsonb;
  v_mouvement uuid;
  v_photos jsonb;
begin
  select id, auth_user_id into strict v_owner, v_user from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select id into strict v_assigne from public.employes
  where actif and role in ('GESTIONNAIRE', 'VENDEUR') limit 1;
  perform set_config('request.jwt.claim.sub', v_user::text, true);

  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test comptable', 1000, 400, 2)
  returning id into v_article;
  v_resultat := app_private.creer_commande_vente_pour_employe(
    v_owner, 'Client test', null, 'Adresse test', 0,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1)),
    array[v_assigne]
  );
  v_commande := (v_resultat ->> 'id')::uuid;
  update public.commandes_vente set cree_le = v_date where id = v_commande;
  perform public.confirmer_livraison_commande_vente(v_commande, 'ESPECES');

  select id into strict v_mouvement from public.tresorerie_mouvements
  where commande_id = v_commande and type = 'VERSEMENT';
  if (select count(*) from public.tresorerie_mouvements
      where commande_id = v_commande and type = 'VERSEMENT') <> 1
    or not exists (
      select 1 from public.obtenir_mouvements_ca()
      where id = v_mouvement and created_at = v_date and total = 1000
    ) or not exists (
      select 1 from public.obtenir_ventes_comptables()
      where commande_vente_id = v_commande and date_comptable = v_date
        and total = 1000 and cout = 400 and created_at <> date_comptable
    ) or not exists (
      select 1 from public.obtenir_historique_mouvements_comptable(100000)
      where id = v_mouvement and date_comptable = v_date
        and created_at at time zone 'UTC' <> date_comptable
    ) then
    raise exception 'La vente doit être imputée au jour de commande sans modifier la date réelle';
  end if;

  select jsonb_agg(jsonb_build_object(
    'ligne_id', id, 'photo', format('retours/%s/%s/test.jpg', v_commande, id)
  )) into v_photos from public.commandes_vente_lignes where commande_id = v_commande;
  perform public.demander_retour_commande_vente(v_commande, 'Test', v_photos);
  perform public.terminer_impression_retour_commande_vente(v_commande);
  if exists (select 1 from public.obtenir_ventes_comptables()
             where commande_vente_id = v_commande)
    or (select coalesce(sum(ca.total), 0)
        from public.obtenir_mouvements_ca() ca
        join public.tresorerie_mouvements m on m.id = ca.id
        where m.commande_id = v_commande and ca.created_at = v_date) <> 0
    or (select count(*) from public.tresorerie_mouvements
        where commande_id = v_commande) <> 2
    or (select quantite from public.articles where id = v_article) <> 2 then
    raise exception 'Le retour doit annuler bénéfice et CA sans mouvement en double';
  end if;

  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.obtenir_ventes_comptables();
    raise exception 'Les ventes comptables exigent une authentification propriétaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
