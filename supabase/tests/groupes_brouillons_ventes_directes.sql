begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_autre_groupe uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
  v_autre_employe uuid := gen_random_uuid();
  v_auth uuid := gen_random_uuid();
  v_brouillon uuid;
  v_commande uuid;
begin
  insert into auth.users(id) values (v_auth);
  insert into public.groupes(id, label)
  values (v_groupe, v_groupe::text), (v_autre_groupe, v_autre_groupe::text);
  insert into public.employes(id, auth_user_id, prenom, nom, role, actif, groupe_id)
  values
    (v_employe, v_auth, 'Test', 'Opérations', 'VENDEUR', true, v_groupe),
    (v_autre_employe, null, 'Test', 'Autre', 'VENDEUR', true, v_autre_groupe);

  insert into public.brouillons_vente (reference, cree_par, role_creation, donnees)
  values (gen_random_uuid()::text, v_employe, 'VENDEUR', '{"lignes":[]}')
  returning id into v_brouillon;
  insert into public.commandes_vente (
    reference, cree_par, groupe_id, client, adresse_livraison, statut
  ) values (
    gen_random_uuid()::text, v_employe, v_groupe, 'Test', 'Test', 'A_VALIDER'
  ) returning id into v_commande;
  insert into public.ventes (vendeuse_id, vendeuse, produit, qte, total, client, cout)
  values (v_employe, 'Test', 'Vente directe', 1, 100, 'Test', 50);

  update public.groupes set actif = false where id = v_groupe;

  begin
    insert into public.brouillons_vente (reference, cree_par, role_creation, donnees)
    values (gen_random_uuid()::text, v_employe, 'VENDEUR', '{"lignes":[]}');
    raise exception 'Un nouveau brouillon doit être refusé';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then
      raise;
    end if;
  end;
  begin
    insert into public.ventes (vendeuse_id, vendeuse, produit, qte, total, client, cout)
    values (v_employe, 'Test', 'Vente directe', 1, 100, 'Test', 50);
    raise exception 'Une nouvelle vente directe doit être refusée';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then
      raise;
    end if;
  end;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  begin
    insert into public.ventes (vendeuse_id, vendeuse, produit, qte, total, client, cout)
    values (v_autre_employe, 'Test', 'Vente directe', 1, 100, 'Test', 50);
    raise exception 'Un employé ne doit pas créer une vente au nom d’un autre groupe';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then
      raise;
    end if;
  end;
  begin
    insert into public.brouillons_vente (reference, cree_par, role_creation, donnees)
    values (gen_random_uuid()::text, v_autre_employe, 'VENDEUR', '{"lignes":[]}');
    raise exception 'Un employé ne doit pas créer un brouillon au nom d’un autre groupe';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'Ce groupe est désactivé : nouvelle opération interdite' then
      raise;
    end if;
  end;
  perform set_config('request.jwt.claim.sub', '', true);

  update public.brouillons_vente
  set donnees = '{"lignes":[],"client":"Mis à jour"}'
  where id = v_brouillon;
  insert into public.ventes (
    vendeuse_id, vendeuse, produit, qte, total, client, cout, commande_vente_id
  ) values (v_employe, 'Test', 'Commande existante', 1, 100, 'Test', 50, v_commande);

  update public.groupes set actif = true where id = v_groupe;
  insert into public.brouillons_vente (reference, cree_par, role_creation, donnees)
  values (gen_random_uuid()::text, v_employe, 'VENDEUR', '{"lignes":[]}');
  insert into public.ventes (vendeuse_id, vendeuse, produit, qte, total, client, cout)
  values (v_employe, 'Test', 'Vente directe', 1, 100, 'Test', 50);
end
$test$;

rollback;
