-- À exécuter avec la migration dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_owner_user uuid;
  v_manager uuid;
  v_manager_user uuid;
  v_compte text;
  v_mode text;
  v_solde bigint;
  v_ca bigint;
  v_mouvement uuid;
  v_commande uuid;
  v_reference text;
  v_vente uuid;
  v_article uuid;
  v_brouillon uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
  v_resultat jsonb;
  v_ligne public.commandes_vente_lignes%rowtype;
begin
  select id, auth_user_id into strict v_owner, v_owner_user
  from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select id, auth_user_id into strict v_manager, v_manager_user from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);

  insert into public.articles (code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test retrait', 1000, 500, 10)
  returning id into v_article;
  v_resultat := public.creer_commande_avec_retrait(
    'Client test', '', 'Adresse test', 300,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1, 'prix_unitaire', 1000)),
    array[v_manager], 'ESPECES', null, '[]'::jsonb
  );
  v_commande := (v_resultat ->> 'id')::uuid;
  if not exists (
    select 1 from public.commandes_vente
    where id = v_commande and retrait_a_la_livraison and paiement = 'ESPECES'
  ) then
    raise exception 'Le retrait de la commande propriétaire n’est pas enregistré';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  v_resultat := public.creer_commande_avec_paiement(
    'Client test', '', 'Adresse test', 300,
    jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1)),
    array[]::uuid[], null, null, '[]'::jsonb
  );
  v_commande := (v_resultat ->> 'id')::uuid;
  select * into strict v_ligne from public.commandes_vente_lignes
  where commande_id = v_commande;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  perform public.valider_commande_avec_retrait(
    v_commande, 300,
    jsonb_build_array(jsonb_build_object(
      'id', v_ligne.id, 'code', v_ligne.code,
      'quantite', v_ligne.quantite, 'prix_unitaire', 1000
    )), array[v_manager], 'MOMO'
  );
  if not exists (
    select 1 from public.commandes_vente
    where id = v_commande and retrait_a_la_livraison and paiement = 'MOMO'
  ) then
    raise exception 'Le retrait de la commande validée n’est pas enregistré';
  end if;

  insert into public.brouillons_vente (reference, cree_par, role_creation, donnees)
  values (
    'TEST-' || gen_random_uuid()::text, v_owner, 'PROPRIETAIRE',
    jsonb_build_object(
      'client', 'Client test', 'adresse', 'Adresse test', 'frais_livraison', 300,
      'assignees', jsonb_build_array(v_manager),
      'lignes', jsonb_build_array(jsonb_build_object(
        'code', v_code, 'quantite', 1, 'prix_unitaire', 1000
      ))
    )
  ) returning id into v_brouillon;
  v_resultat := public.soumettre_brouillon_avec_retrait(
    v_brouillon, 1, '[]'::jsonb, 'ESPECES', null
  );
  if not exists (
    select 1 from public.commandes_vente
    where id = (v_resultat ->> 'id')::uuid and retrait_a_la_livraison
      and paiement = 'ESPECES'
  ) then
    raise exception 'Le retrait du brouillon soumis n’est pas enregistré';
  end if;

  foreach v_compte in array array['ESPECE', 'MOMO'] loop
    select solde into strict v_solde from public.tresorerie_comptes where type = v_compte;
    select coalesce(sum(total), 0) into v_ca from public.obtenir_mouvements_ca();
    v_mouvement := public.enregistrer_mouvement_tresorerie_idempotent(
      gen_random_uuid(), 'VERSEMENT', 1000, null, v_compte, 'Dépôt test'
    );
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_solde + 1000
      or not exists (select 1 from public.obtenir_historique_tresorerie() where id = v_mouvement)
      or exists (select 1 from public.obtenir_mouvements_ca() where id = v_mouvement)
      or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca then
      raise exception 'Le dépôt manuel % doit affecter la trésorerie seulement', v_compte;
    end if;
    v_mouvement := public.enregistrer_mouvement_tresorerie_idempotent(
      gen_random_uuid(), 'RETRAIT', 700, v_compte, null, 'Retrait test'
    );
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_solde + 300
      or not exists (select 1 from public.obtenir_historique_tresorerie() where id = v_mouvement)
      or exists (select 1 from public.obtenir_mouvements_ca() where id = v_mouvement)
      or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca then
      raise exception 'Le retrait manuel % doit affecter la trésorerie seulement', v_compte;
    end if;
  end loop;

  select coalesce(sum(total), 0) into v_ca from public.obtenir_mouvements_ca();
  insert into public.ventes (vendeuse_id, vendeuse, produit, qte, total, client, cout)
  values (v_owner, 'Test', 'Vente directe test', 1, 1000, 'Client test', 0)
  returning id into v_vente;
  if (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca + 1000 then
    raise exception 'La vente directe sans mouvement manque au CA';
  end if;
  update public.ventes set annulee_le = now() where id = v_vente;
  if (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca then
    raise exception 'Une vente directe annulée reste dans le CA';
  end if;

  foreach v_mode in array array['ESPECES', 'MOMO', 'ORANGE_MONEY'] loop
    v_compte := case when v_mode = 'ESPECES' then 'ESPECE' else 'MOMO' end;
    select solde into strict v_solde from public.tresorerie_comptes where type = v_compte;
    select coalesce(sum(total), 0) into v_ca from public.obtenir_mouvements_ca();
    v_reference := 'TEST-' || gen_random_uuid()::text;
    insert into public.commandes_vente (
      reference, cree_par, client, adresse_livraison, statut, total,
      montant_marchandise, frais_livraison
    ) values (
      v_reference, v_owner, 'Client test', 'Adresse test', 'A_VALIDER', 1300, 1000, 300
    ) returning id into v_commande;
    update public.commandes_vente
    set retrait_a_la_livraison = true, paiement = v_mode, statut = 'EN_ATTENTE'
    where id = v_commande;
    update public.commandes_vente set statut = 'LIVREE' where id = v_commande;
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_solde
      or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca
      or (select count(*) from public.tresorerie_mouvements where commande_id = v_commande) <> 2
      or not exists (
        select 1 from public.obtenir_retraits_commandes()
        where commande_id = v_commande and montant_retrait = 1000 and compte = v_compte
      ) then
      raise exception 'Vente avec retrait incorrecte : %', v_mode;
    end if;
    update public.commandes_vente set statut = 'LIVREE' where id = v_commande;
    if (select count(*) from public.tresorerie_mouvements where commande_id = v_commande) <> 2 then
      raise exception 'Livraison dupliquée : %', v_mode;
    end if;
    update public.commandes_vente set statut = 'RETOURNEE' where id = v_commande;
    if (select solde from public.tresorerie_comptes where type = v_compte) <> v_solde
      or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca then
      raise exception 'Compensation du retour incorrecte : %', v_mode;
    end if;
  end loop;

  select solde into strict v_solde from public.tresorerie_comptes where type = 'ESPECE';
  select coalesce(sum(total), 0) into v_ca from public.obtenir_mouvements_ca();
  insert into public.commandes_vente (
    reference, cree_par, client, adresse_livraison, statut, total, montant_marchandise
  ) values (
    'TEST-' || gen_random_uuid()::text, v_owner, 'Client test', 'Adresse test',
    'A_VALIDER', 1000, 1000
  ) returning id into v_commande;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    update public.commandes_vente set retrait_a_la_livraison = true where id = v_commande;
    raise exception 'Un gestionnaire peut choisir un retrait';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  update public.commandes_vente set statut = 'EN_ATTENTE', paiement = 'ESPECES'
  where id = v_commande;
  update public.commandes_vente set statut = 'LIVREE' where id = v_commande;
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_solde + 1000
    or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca + 1000
    or (select count(*) from public.tresorerie_mouvements where commande_id = v_commande) <> 1 then
    raise exception 'La vente sans retrait ne crédite pas le CA et le solde';
  end if;
  update public.commandes_vente set statut = 'RETOURNEE' where id = v_commande;
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_solde
    or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca then
    raise exception 'Le remboursement de la vente doit réduire le solde et le CA';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    perform public.obtenir_mouvements_ca();
    raise exception 'CA accessible à un gestionnaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.obtenir_retraits_commandes();
    raise exception 'Rapport accessible à un gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
