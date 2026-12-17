-- À exécuter avant la migration, dans une transaction qui sera annulée.
do $prepare$
declare
  v_role text;
  v_auth uuid;
  v_auth_vendeur uuid := gen_random_uuid();
  v_auth_manager uuid := gen_random_uuid();
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_vendeur_a uuid := gen_random_uuid();
  v_vendeur_b uuid := gen_random_uuid();
  v_manager uuid := gen_random_uuid();
  v_commande_a uuid := gen_random_uuid();
  v_commande_b uuid := gen_random_uuid();
begin
  foreach v_role in array array['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'] loop
    select e.auth_user_id into v_auth
    from public.employes e
    where e.role = v_role and e.actif and e.auth_user_id is not null
    limit 1;
    if v_auth is not null then
      perform set_config('test.vente_auth_' || lower(v_role), v_auth::text, true);
    elsif v_role <> 'LIVREUR' then
      raise exception 'Profil indisponible : %', v_role;
    end if;
  end loop;
  insert into auth.users(id) values (v_auth_vendeur), (v_auth_manager);
  insert into public.groupes(id, label) values
    (v_groupe_a, 'TEST-A-' || v_groupe_a::text),
    (v_groupe_b, 'TEST-B-' || v_groupe_b::text);
  insert into public.employes(id, prenom, nom, role, groupe_id, auth_user_id)
  values
    (v_vendeur_a, 'Test', 'A', 'VENDEUR', v_groupe_a, v_auth_vendeur),
    (v_vendeur_b, 'Test', 'B', 'VENDEUR', v_groupe_b, null),
    (v_manager, 'Test', 'Manager', 'GESTIONNAIRE', v_groupe_a, v_auth_manager);
  insert into public.commandes_vente(id, reference, cree_par, client, adresse_livraison, statut)
  values
    (v_commande_a, 'TEST-' || v_commande_a::text, v_vendeur_a, 'Test', 'Test', 'EN_ATTENTE'),
    (v_commande_b, 'TEST-' || v_commande_b::text, v_vendeur_b, 'Test', 'Test', 'EN_ATTENTE');
  insert into public.ventes(vendeuse_id, produit, qte, total, commande_vente_id)
  values
    (v_vendeur_a, 'Test A', 1, 100, v_commande_a),
    (v_vendeur_b, 'Test B', 1, 100, v_commande_b),
    (v_vendeur_a, 'Test masqué', 1, 100, v_commande_b);
  perform set_config('test.vente_auth_vendeur_test', v_auth_vendeur::text, true);
  perform set_config('test.vente_auth_gestionnaire_test', v_auth_manager::text, true);
  perform set_config('test.vente_commande_a', v_commande_a::text, true);
  perform set_config('test.vente_commande_b', v_commande_b::text, true);
end
$prepare$;

set local role authenticated;
do $baseline$
declare
  v_role text;
  v_auth text;
  v_commandes text;
  v_ventes text;
  v_lignes text;
begin
  foreach v_role in array array[
    'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR',
    'GESTIONNAIRE_TEST', 'VENDEUR_TEST'
  ] loop
    v_auth := current_setting('test.vente_auth_' || lower(v_role), true);
    if v_auth is null or v_auth = '' then continue; end if;
    perform set_config('request.jwt.claim.sub', v_auth, true);
    if v_role = 'VENDEUR_TEST' and (
      not exists (select 1 from public.commandes_vente
        where id = current_setting('test.vente_commande_a')::uuid)
      or exists (select 1 from public.commandes_vente
        where id = current_setting('test.vente_commande_b')::uuid)
    ) then
      raise exception 'Le cas de commande masquée entre groupes est invalide';
    end if;
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_commandes from public.commandes_vente;
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_ventes from public.ventes;
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_lignes from public.commandes_vente_lignes;
    perform set_config('test.vente_commandes_' || lower(v_role), v_commandes, true);
    perform set_config('test.vente_ventes_' || lower(v_role), v_ventes, true);
    perform set_config('test.vente_lignes_' || lower(v_role), v_lignes, true);
  end loop;
end
$baseline$;
reset role;
