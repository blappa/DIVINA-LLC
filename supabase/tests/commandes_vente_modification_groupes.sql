begin;

do $test$
declare
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_auth_a uuid := gen_random_uuid();
  v_auth_b uuid := gen_random_uuid();
  v_proprietaire_a uuid := gen_random_uuid();
  v_proprietaire_b uuid := gen_random_uuid();
  v_vendeur_a uuid := gen_random_uuid();
  v_vendeur_b uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_commande_a uuid := gen_random_uuid();
  v_commande_b uuid := gen_random_uuid();
  v_ligne_a uuid := gen_random_uuid();
  v_ligne_b uuid := gen_random_uuid();
  v_version timestamptz;
  v_lignes jsonb;
begin
  perform set_config('request.jwt.claim.sub', '', true);
  insert into auth.users(id) values (v_auth_a), (v_auth_b);
  insert into public.groupes(id, label) values
    (v_groupe_a, v_groupe_a::text), (v_groupe_b, v_groupe_b::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_proprietaire_a, v_auth_a, 'Test', 'A', 'PROPRIETAIRE', true, v_groupe_a),
    (v_proprietaire_b, v_auth_b, 'Test', 'B', 'PROPRIETAIRE', true, v_groupe_b),
    (v_vendeur_a, null, 'Vendeur', 'A', 'VENDEUR', true, v_groupe_a),
    (v_vendeur_b, null, 'Vendeur', 'B', 'VENDEUR', true, v_groupe_b);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
  values (v_article, v_article::text, 'Article test', 1000, 100, 10);
  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, adresse_livraison,
    statut, cree_le, frais_livraison, montant_marchandise, total
  ) values
    (v_commande_a, v_commande_a::text, v_vendeur_a, v_groupe_a,
     'Client A', 'Adresse', 'A_VALIDER', now(), 0, 1000, 1000),
    (v_commande_b, v_commande_b::text, v_vendeur_b, v_groupe_b,
     'Client B', 'Adresse', 'A_VALIDER', now(), 0, 1000, 1000);
  insert into public.commandes_vente_lignes(
    id, commande_id, article_id, code, produit, quantite,
    prix_unitaire, prix_recu_client, total
  ) values
    (v_ligne_a, v_commande_a, v_article, v_article::text,
     'Article test', 1, 1000, 1000, 1000),
    (v_ligne_b, v_commande_b, v_article, v_article::text,
     'Article test', 1, 1000, 1000, 1000);

  perform set_config('request.jwt.claim.sub', v_auth_a::text, true);
  select updated_at into v_version from public.commandes_vente where id = v_commande_b;
  v_lignes := jsonb_build_array(jsonb_build_object(
    'id', v_ligne_b, 'code', v_article::text, 'quantite', 1, 'prix_unitaire', 1000
  ));
  begin
    perform public.modifier_commande_vente_en_attente_sans_remise(
      v_commande_b, v_version, 'Modifié', null, 'Adresse', 0, v_lignes);
    raise exception 'Modification intergroupe acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.valider_commande_vente(v_commande_b, 0, v_lignes, array[v_vendeur_b]);
    raise exception 'Validation intergroupe acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.valider_commande_avec_modifications_sans_remise(
      v_commande_b, 0, v_lignes, array[v_vendeur_b]);
    raise exception 'Validation avec modifications intergroupe acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  assert (select client = 'Client B' and statut = 'A_VALIDER'
    from public.commandes_vente where id = v_commande_b);

  select updated_at into v_version from public.commandes_vente where id = v_commande_a;
  v_lignes := jsonb_build_array(jsonb_build_object(
    'id', v_ligne_a, 'code', v_article::text, 'quantite', 1, 'prix_unitaire', 900
  ));
  perform public.modifier_commande_vente_en_attente_sans_remise(
    v_commande_a, v_version, 'Client modifié', null, 'Adresse', 0, v_lignes);
  assert (select client = 'Client modifié' from public.commandes_vente where id = v_commande_a);
  assert (select prix_a_valider = 900 from public.commandes_vente_lignes where id = v_ligne_a);

  begin
    perform public.valider_commande_vente(v_commande_a, 0, v_lignes, array[v_vendeur_b]);
    raise exception 'Affectation intergroupe acceptée';
  exception when invalid_parameter_value then null;
  end;
  assert (select statut = 'A_VALIDER' from public.commandes_vente where id = v_commande_a);
  perform public.valider_commande_avec_modifications_sans_remise(
    v_commande_a, 0, v_lignes, array[v_vendeur_a]);
  assert (select statut = 'EN_ATTENTE' and assigne_a = v_vendeur_a
    from public.commandes_vente where id = v_commande_a);
  assert exists (
    select 1 from public.commandes_vente_modifications m
    where m.commande_id = v_commande_a and m.acteur_id = v_proprietaire_a
      and exists (
        select 1 from jsonb_array_elements(m.avant -> 'lignes') l
        where (l ->> 'prix_unitaire')::integer = 1000
      )
      and exists (
        select 1 from jsonb_array_elements(m.apres -> 'lignes') l
        where (l ->> 'prix_unitaire')::integer = 900
      )
  );

  update public.commandes_vente set groupe_id = null where id = v_commande_b;
  begin
    perform public.valider_commande_vente(v_commande_b, 0, v_lignes, array[v_vendeur_a]);
    raise exception 'Commande historique intergroupe acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth_b::text, true);
  v_lignes := jsonb_build_array(jsonb_build_object(
    'id', v_ligne_b, 'code', v_article::text, 'quantite', 1, 'prix_unitaire', 1000
  ));
  perform public.valider_commande_vente(v_commande_b, 0, v_lignes, array[v_vendeur_b]);
  assert (select statut = 'EN_ATTENTE' from public.commandes_vente where id = v_commande_b);
end
$test$;

rollback;
