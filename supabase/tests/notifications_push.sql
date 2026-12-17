-- À exécuter avec la migration dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_owner_user uuid;
  v_manager uuid;
  v_manager_user uuid;
  v_article uuid;
  v_event uuid;
  v_demande uuid;
  v_commande uuid;
  v_appareil uuid;
  v_reserve record;
  v_envoye uuid;
  v_jeton text := 'test-push-' || gen_random_uuid()::text;
begin
  select id, auth_user_id into strict v_owner, v_owner_user
  from public.employes where actif and role = 'PROPRIETAIRE'
    and auth_user_id is not null limit 1;
  select id, auth_user_id into strict v_manager, v_manager_user
  from public.employes where actif and role = 'GESTIONNAIRE'
    and auth_user_id is not null limit 1;

  if has_function_privilege('authenticated', 'public.reserver_envois_push(integer)', 'execute')
    or has_function_privilege('anon', 'public.reserver_envois_push(integer)', 'execute')
    or has_function_privilege('authenticated', 'public.terminer_envoi_push(uuid,uuid,boolean,boolean,text)', 'execute')
    or not has_function_privilege('service_role', 'public.reserver_envois_push(integer)', 'execute') then
    raise exception 'Permissions de la file push incorrectes';
  end if;
  if has_function_privilege('anon', 'public.notification_couverte_par_push(text,uuid,text)', 'execute')
    or not has_function_privilege('authenticated', 'public.notification_couverte_par_push(text,uuid,text)', 'execute') then
    raise exception 'Permissions de coordination push incorrectes';
  end if;

  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  perform public.enregistrer_appareil_push(v_jeton);
  select id into strict v_appareil from app_private.appareils_push where jeton = v_jeton;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values ('TEST-' || gen_random_uuid()::text, 'Article test push', 100, 50, 1)
  returning id into v_article;
  insert into public.notifications_employes (
    employe_id, article_id, produit, ancien_code, nouveau_code, message
  ) values (v_owner, v_article, 'Test', 'ancien', 'nouveau', 'Test')
  returning id into v_event;
  if not exists (
    select 1 from app_private.envois_push
    where appareil_id = v_appareil and evenement_id = v_event
      and type = 'code_barres' and element_id = v_event
  ) then
    raise exception 'Notification non ajoutée à la file';
  end if;
  if not public.notification_couverte_par_push(v_jeton, v_event, 'code_barres')
    or public.notification_couverte_par_push(v_jeton, v_event, 'commande')
    or public.notification_couverte_par_push('autre-jeton', v_event, 'code_barres') then
    raise exception 'Couverture push incorrecte pour le téléphone';
  end if;
  update app_private.envois_push set expiration_le = now() - interval '1 minute'
  where appareil_id = v_appareil and evenement_id = v_event;
  if public.notification_couverte_par_push(v_jeton, v_event, 'code_barres') then
    raise exception 'Un envoi expiré ne doit pas bloquer l’alerte locale';
  end if;
  update app_private.envois_push set expiration_le = now() + interval '1 day'
  where appareil_id = v_appareil and evenement_id = v_event;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  if public.notification_couverte_par_push(v_jeton, v_event, 'code_barres') then
    raise exception 'Un autre utilisateur ne doit pas voir la couverture push';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  select * into strict v_reserve from public.reserver_envois_push(50)
  where evenement_id = v_event and jeton = v_jeton;
  if public.resoudre_notification_push(v_reserve.id) <>
    jsonb_build_object('type', 'code_barres', 'id', v_event) then
    raise exception 'Résolution de la notification incorrecte';
  end if;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    perform public.resoudre_notification_push(v_reserve.id);
    raise exception 'Une notification d’un autre utilisateur est accessible';
  exception when no_data_found then
    null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  if exists (select 1 from public.reserver_envois_push(50) where evenement_id = v_event) then
    raise exception 'Un envoi réservé a été réservé une seconde fois';
  end if;
  perform public.terminer_envoi_push(v_reserve.id, v_reserve.verrou, false, false, 'erreur test');
  if not exists (
    select 1 from app_private.envois_push
    where id = v_reserve.id and envoye_le is null and erreur = 'erreur test'
      and disponible_le > now()
  ) then
    raise exception 'Échec push non remis en file';
  end if;

  insert into public.demandes_reimpression_etiquette (
    article_id, demandeur_id, destinataire_id, code, produit, statut
  ) values (v_article, v_manager, v_manager, 'TEST', 'Test', 'A_VALIDER')
  returning id into v_demande;
  if not exists (
    select 1 from app_private.envois_push
    where appareil_id = v_appareil and evenement_id = v_demande and type = 'reimpression'
  ) then
    raise exception 'Demande de réimpression non transmise au propriétaire';
  end if;
  update public.demandes_reimpression_etiquette
  set statut = 'A_IMPRIMER' where id = v_demande;
  if exists (
    select 1 from app_private.envois_push where evenement_id = v_demande
  ) then
    raise exception 'Ancienne alerte de validation non annulée';
  end if;

  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total,
    montant_marchandise, frais_livraison
  ) values (
    'TEST-' || gen_random_uuid()::text, v_owner, 'Client test', 'Adresse test',
    'A_VALIDER', 100, 100, 0
  ) returning id into v_commande;
  insert into public.notifications_livraisons (employe_id, commande_id, type, message)
  values (v_owner, v_commande, 'A_ACCEPTER', 'Test') returning id into v_event;
  if not exists (
    select 1 from app_private.envois_push
    where evenement_id = v_event and alerte = 'A_ACCEPTER'
      and expiration_le = now() + interval '10 minutes'
  ) then
    raise exception 'La proposition de livraison doit expirer après dix minutes';
  end if;

  insert into app_private.envois_push (
    appareil_id, evenement_id, type, element_id, envoye_le
  ) values (v_appareil, gen_random_uuid(), 'commande', v_commande, now())
  returning id into v_envoye;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  perform public.enregistrer_appareil_push(v_jeton);
  if exists (select 1 from app_private.envois_push where id in (v_reserve.id, v_envoye)) then
    raise exception 'Notifications de l’ancien utilisateur encore accessibles';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  perform public.retirer_appareil_push(v_jeton);
  if not exists (select 1 from app_private.appareils_push where id = v_appareil) then
    raise exception 'Un autre utilisateur a désenregistré cet appareil';
  end if;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  perform public.retirer_appareil_push(v_jeton);
  if exists (select 1 from app_private.appareils_push where id = v_appareil) then
    raise exception 'Désenregistrement de l’appareil échoué';
  end if;
end
$test$;
