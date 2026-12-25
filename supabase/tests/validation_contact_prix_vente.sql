-- Exécuter sur une base de test avec un groupe ayant un employé actif de chaque rôle.
-- Les identités et les données du test restent dans cette transaction.
begin;
do $horaires$
begin
  assert app_private.horaire_acceptation_livreur('2026-12-22 05:59:59 Africa/Douala') is false;
  assert app_private.horaire_acceptation_livreur('2026-12-22 06:00:00 Africa/Douala') is true;
  assert app_private.horaire_acceptation_livreur('2026-12-22 14:59:59 Africa/Douala') is true;
  assert app_private.horaire_acceptation_livreur('2026-12-22 15:00:00 Africa/Douala') is false;
end
$horaires$;
do $test$
declare
  proprio public.employes%rowtype;
  gestionnaire public.employes%rowtype;
  vendeur public.employes%rowtype;
  auteur public.employes%rowtype;
  code_test text := 'TEST-' || gen_random_uuid();
  resultat jsonb;
  commande uuid;
  lignes jsonb;
  version_commande timestamptz;
  tarif integer;
  remise numeric;
  prix_1100 integer;
  prix_1200 integer;
  prix_1080 integer;
begin
  select p.* into strict proprio from public.employes p
    where p.actif and p.role = 'PROPRIETAIRE' and p.auth_user_id is not null
      and p.groupe_id is not null
      and exists (select 1 from public.employes e
        where e.actif and e.role = 'GESTIONNAIRE' and e.auth_user_id is not null
          and e.groupe_id = p.groupe_id)
      and exists (select 1 from public.employes e
        where e.actif and e.role = 'VENDEUR' and e.auth_user_id is not null
          and e.groupe_id = p.groupe_id)
    limit 1;
  select * into strict gestionnaire from public.employes
    where actif and role = 'GESTIONNAIRE' and auth_user_id is not null
      and groupe_id = proprio.groupe_id limit 1;
  select * into strict vendeur from public.employes
    where actif and role = 'VENDEUR' and auth_user_id is not null
      and groupe_id = proprio.groupe_id limit 1;

  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
    values (code_test, 'Article test', 1000, 100, 20);
  select app_private.remise_article(id) into remise
    from public.articles where code = code_test;
  tarif := round(1000::numeric * (100 - remise) / 100)::integer;
  prix_1100 := round(1100::numeric * (100 - remise) / 100)::integer;
  prix_1200 := round(1200::numeric * (100 - remise) / 100)::integer;
  prix_1080 := round(1080::numeric * (100 - remise) / 100)::integer;
  for auteur in select * from public.employes where id in (vendeur.id, gestionnaire.id)
  loop
    perform set_config('request.jwt.claim.sub', auteur.auth_user_id::text, true);
    resultat := public.creer_commande_avec_paiement(
      'Client test', ' 612345678 ', 'Adresse', 50,
      jsonb_build_array(
        jsonb_build_object('code', code_test, 'quantite', 2, 'prix_recu_client', 1100),
        jsonb_build_object('code', code_test, 'quantite', 1, 'prix_recu_client', 1200)
      ), '{}', null, null, '[]');
    commande := (resultat ->> 'id')::uuid;
    assert resultat ->> 'statut' = 'A_VALIDER';
    assert resultat ->> 'client_telephone' is null;
    assert (resultat ->> 'total')::integer = prix_1100 * 2 + prix_1200 + 50;
    assert (resultat ->> 'total_reel_encaisse')::integer = prix_1100 * 2 + prix_1200 + 50;
    assert (select array_agg(prix_propose order by quantite) = array[1200,1100]
        and bool_and(prix_unitaire = tarif)
      from public.commandes_vente_lignes where commande_id = commande);
    assert (select total = prix_1100 * 2 + prix_1200 + 50 and client_telephone is null
      from public.commandes_vente where id = commande);
    assert (select telephone = '612345678' and demandeur_id = auteur.id
      from app_private.demandes_contact_commande_vente where commande_id = commande);
    assert exists(select 1 from public.notifications_commandes_vente
      where commande_vente_id = commande and type = 'CONTACT_CLIENT_A_VALIDER'
        and employe_id = proprio.id);
    begin
      perform public.traiter_demande_contact_commande_vente(commande, true);
      raise exception 'Un employé a validé son propre contact';
    exception when insufficient_privilege then null;
    end;

    select updated_at into version_commande from public.commandes_vente where id = commande;
    select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'quantite', quantite,
      'prix_unitaire', prix_unitaire)) into lignes
      from public.commandes_vente_lignes where commande_id = commande;
    perform public.modifier_commande_vente_en_attente(
      commande, version_commande, 'Client test', '611223344', 'Adresse', 50, lignes);
    assert (select client_telephone is null and total = prix_1100 * 2 + prix_1200 + 50
      from public.commandes_vente where id = commande);
    assert (select telephone = '611223344' and demandeur_id = auteur.id
      from app_private.demandes_contact_commande_vente where commande_id = commande);
    assert (select count(*) = 1 from public.notifications_commandes_vente
      where commande_vente_id = commande and type = 'CONTACT_CLIENT_A_VALIDER'
        and employe_id = proprio.id);
    select updated_at into version_commande from public.commandes_vente where id = commande;
    select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'quantite', quantite,
      'prix_unitaire', prix_unitaire) ||
      case when quantite = 2 then '{"prix_recu_client":1080}'::jsonb else '{}'::jsonb end)
      into lignes from public.commandes_vente_lignes where commande_id = commande;
    perform public.modifier_commande_vente_en_attente(
      commande, version_commande, 'Client test', null, 'Adresse', 50, lignes);
    assert (select total = prix_1080 * 2 + prix_1200 + 50
      from public.commandes_vente where id = commande);
    assert (select array_agg(prix_propose order by quantite) = array[1200,1080]
      from public.commandes_vente_lignes where commande_id = commande);
    perform set_config('request.jwt.claim.sub', proprio.auth_user_id::text, true);
    if auteur.role = 'VENDEUR' then
      perform public.traiter_demande_contact_commande_vente(commande, true);
      assert (select client_telephone = '611223344' and not contact_gestionnaire_autorise
        from public.commandes_vente where id = commande);
      select updated_at into version_commande from public.commandes_vente where id = commande;
      select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'quantite', quantite,
        'prix_unitaire', case when quantite = 2 then 1050 else 1200 end,
        'prix_recu_client', 1)) into lignes
      from public.commandes_vente_lignes where commande_id = commande;
      perform public.modifier_commande_vente_en_attente(
        commande, version_commande, 'Client test', null, 'Adresse', 50, lignes);
      assert (select total = 3350 and statut = 'A_VALIDER'
        and client_telephone = '611223344' from public.commandes_vente where id = commande);
      assert (select array_agg(prix_propose order by quantite) = array[1200,1080]
        and array_agg(prix_a_valider order by quantite) = array[1200,1050]
        and bool_and(prix_unitaire = tarif)
        from public.commandes_vente_lignes where commande_id = commande);
      resultat := public.valider_commande_avec_paiement(commande, 50, lignes,
        array[gestionnaire.id], 'MOMO');
      assert (resultat ->> 'total')::integer = 3350;
      assert exists (
        select 1 from public.commandes_vente_modifications m
        where m.commande_id = commande and m.acteur_id = proprio.id
          and m.avant is distinct from m.apres
          and exists (
            select 1 from jsonb_array_elements(m.avant -> 'lignes') l
            where (l ->> 'prix_propose')::integer = 1080
              and (l ->> 'prix_propose_net')::integer = prix_1080
          )
      );
      assert (select array_agg(prix_propose order by quantite) = array[1200,1080]
          and bool_and(prix_recu_client = prix_unitaire and prix_a_valider is null)
        from public.commandes_vente_lignes where commande_id = commande);
      assert exists(select 1 from public.notifications_commandes_vente
        where commande_vente_id = commande and employe_id = vendeur.id
          and type = 'COMMANDE_VALIDEE' and message like '%corrigés%');
      assert exists(select 1 from public.notifications_commandes_vente
        where commande_vente_id = commande and employe_id = gestionnaire.id
          and type = 'COMMANDE_A_LIVRER');
      select updated_at into version_commande from public.commandes_vente where id = commande;
      begin
        perform public.modifier_commande_vente_en_attente(commande, version_commande,
          'Client test', null, 'Adresse', 50, jsonb_set(lignes, '{0,prix_unitaire}', '42'));
        raise exception 'Modification du prix après validation';
      exception when insufficient_privilege then null;
      end;
    else
      perform public.traiter_demande_contact_commande_vente(commande, false);
      assert (select client_telephone is null from public.commandes_vente where id = commande);
      perform public.rejeter_commande_vente_a_valider(commande, 'Prix refusés');
      assert exists(select 1 from public.notifications_commandes_vente
        where commande_vente_id = commande and employe_id = gestionnaire.id
          and type = 'COMMANDE_ANNULEE' and message like '%Prix refusés%');
      assert (select sum(prix_propose * quantite) = 3360 and bool_and(prix_unitaire = tarif)
        from public.commandes_vente_lignes where commande_id = commande);
    end if;
    assert not exists(select 1 from app_private.demandes_contact_commande_vente
      where commande_id = commande);
  end loop;

  resultat := public.creer_commande_avec_paiement(
    'Client', null, 'Adresse', 0,
    jsonb_build_array(jsonb_build_object('code', code_test, 'quantite', 1, 'prix_unitaire', 800)),
    array[gestionnaire.id], 'MOMO', null, '[]');
  commande := (resultat ->> 'id')::uuid;
  select updated_at into version_commande from public.commandes_vente where id = commande;
  select jsonb_agg(jsonb_build_object('id', id, 'code', code, 'quantite', quantite,
    'prix_unitaire', prix_unitaire)) into lignes from public.commandes_vente_lignes
    where commande_id = commande;
  perform public.modifier_commande_vente_en_attente(
    commande, version_commande, 'Client', '699999999', 'Adresse', 100, lignes);
  assert (select client_telephone = '699999999' and total = montant_marchandise + 100
    from public.commandes_vente where id = commande);
  perform public.modifier_contact_commande_vente(commande, '677777777');
  assert (select client_telephone = '677777777' and statut = 'EN_ATTENTE'
    from public.commandes_vente where id = commande);
end
$test$;
rollback;
