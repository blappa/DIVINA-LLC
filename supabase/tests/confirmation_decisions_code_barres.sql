begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_auth_auteur uuid := gen_random_uuid();
  v_auth_autre uuid := gen_random_uuid();
  v_auteur uuid := gen_random_uuid();
  v_autre uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_demande uuid := gen_random_uuid();
  v_autre_demande uuid := gen_random_uuid();
  v_notification uuid;
begin
  insert into auth.users(id) values (v_auth_auteur), (v_auth_autre);
  insert into public.groupes(id, label) values (v_groupe, v_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_auteur, v_auth_auteur, 'Test', 'Auteur', 'VENDEUR', true, v_groupe),
    (v_autre, v_auth_autre, 'Test', 'Autre', 'GESTIONNAIRE', true, v_groupe);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite, actif, supprime_definitivement)
  values (v_article, v_article::text, 'Article test', 900, 400, 4, true, false);
  insert into public.demandes_code_barres_articles(id, article_id, demandeur_id, ancien_code)
  values
    (v_demande, v_article, v_auteur, v_article::text),
    (v_autre_demande, v_article, v_autre, v_article::text);
  insert into public.notifications_demandes_code_barres(demande_id, employe_id, lue_le)
  values (v_demande, v_auteur, now());

  update public.demandes_code_barres_articles
  set statut = 'REFUSEE', traite_le = now(), traite_par = v_autre
  where id = v_demande;
  select id into strict v_notification
  from public.notifications_demandes_code_barres
  where demande_id = v_demande and employe_id = v_auteur and lue_le is null;

  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  begin
    perform public.confirmer_decision_code_barres(v_demande);
    raise exception 'Un autre employé ne doit pas confirmer la décision';
  exception when no_data_found then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_auteur::text, true);
  perform public.marquer_notification_demande_code_barres(v_notification, true);
  if not exists (
    select 1 from public.get_notifications_demandes_code_barres()
    where id = v_notification and lue_le is null and doit_confirmer
  ) then
    raise exception 'La lecture ne doit pas confirmer la décision';
  end if;
  if not exists (
    select 1 from public.get_etat_demandes_code_barres()
    where demande_id = v_demande and confirme_le is null
  ) then
    raise exception 'La décision non confirmée doit apparaître sur la fiche';
  end if;
  perform public.confirmer_decision_code_barres(v_demande);
  perform public.confirmer_decision_code_barres(v_demande);
  if not exists (
    select 1 from public.get_notifications_demandes_code_barres()
    where id = v_notification and lue_le is not null and not doit_confirmer
  ) then
    raise exception 'La confirmation doit arrêter le signalement';
  end if;
  if not exists (
    select 1 from public.get_etat_demandes_code_barres()
    where demande_id = v_demande and confirme_le is not null
  ) then
    raise exception 'La décision confirmée doit rester visible un mois';
  end if;

  update public.demandes_code_barres_articles
  set traite_le = now() - interval '33 days', confirme_le = now() - interval '32 days'
  where id = v_demande;
  if exists (
    select 1 from public.get_etat_demandes_code_barres()
    where demande_id = v_demande
  ) then
    raise exception 'La décision confirmée doit disparaître après un mois';
  end if;
  update public.demandes_code_barres_articles
  set statut = 'VALIDEE', traite_le = now() - interval '33 days',
      traite_par = v_auteur, nouveau_code = 'nouveau-test'
  where id = v_autre_demande;
  perform set_config('request.jwt.claim.sub', v_auth_autre::text, true);
  if not exists (
    select 1 from public.get_etat_demandes_code_barres()
    where demande_id = v_autre_demande and confirme_le is null
  ) then
    raise exception 'Une décision non confirmée ne doit pas expirer';
  end if;
end
$test$;

rollback;
