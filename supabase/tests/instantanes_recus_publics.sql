begin;

do $test$
declare
  v_groupe uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_commande uuid := gen_random_uuid();
  v_vide uuid := gen_random_uuid();
  v_ligne uuid := gen_random_uuid();
  v_instantane jsonb;
begin
  insert into public.groupes(id, label) values (v_groupe, v_groupe::text);
  insert into public.employes(id, prenom, nom, role, actif, groupe_id)
  values (v_employe, 'Test', 'Vendeur', 'VENDEUR', true, v_groupe);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
  values (v_article, v_article::text, 'Article test', 1000, 100, 10);
  insert into public.commandes_vente(
    id, reference, cree_par, groupe_id, client, client_telephone,
    adresse_livraison, statut, cree_le, frais_livraison, montant_marchandise, total
  ) values
    (v_commande, 'CV-' || v_commande::text, v_employe, v_groupe,
      'Client privé', '237612345678', 'Adresse privée', 'A_VALIDER', now(), 50, 0, 50),
    (v_vide, 'CV-' || v_vide::text, v_employe, v_groupe,
      'Client privé', null, 'Adresse privée', 'A_VALIDER', now(), 0, 0, 0);
  insert into public.commandes_vente_lignes(
    id, commande_id, article_id, code, produit, quantite,
    prix_unitaire, prix_propose, prix_recu_client, total
  ) values
    (v_ligne, v_commande, v_article, v_article::text,
      'Article test', 2, 1000, 700, 700, 2000),
    (gen_random_uuid(), v_commande, v_article, v_article::text,
      'Article test', 1, 1000, null, 1000, 1000);

  perform app_private.creer_instantane_recu_public(v_commande);
  select to_jsonb(r) into strict v_instantane
  from app_private.recus_publics_instantanes r where commande_id = v_commande;
  assert (v_instantane ->> 'montant_reel_encaisse')::integer = 2400;
  assert (v_instantane ->> 'total_reel_encaisse')::integer = 2450;
  assert jsonb_array_length(v_instantane -> 'lignes') = 2;
  assert exists (
    select 1 from jsonb_array_elements(v_instantane -> 'lignes') l
    where (l ->> 'quantite')::integer = 2
      and (l ->> 'prix_recu_client')::integer = 700
      and (l ->> 'total_recu_client')::integer = 1400
      and not (l ? 'code') and not (l ? 'article_id')
  );
  assert not (v_instantane ? 'client');
  assert not (v_instantane ? 'client_telephone');
  assert not (v_instantane ? 'adresse_livraison');

  begin
    update app_private.recus_publics_instantanes
    set reference = 'REFERENCE MODIFIEE' where commande_id = v_commande;
    raise exception 'La modification de l’instantané a été acceptée.';
  exception when sqlstate '55000' then
    null;
  end;

  update public.commandes_vente_lignes
  set prix_propose = 600, prix_recu_client = 600 where id = v_ligne;
  update public.commandes_vente set frais_livraison = 100 where id = v_commande;
  perform app_private.creer_instantane_recu_public(v_commande);
  assert v_instantane = (
    select to_jsonb(r) from app_private.recus_publics_instantanes r
    where commande_id = v_commande
  );

  begin
    perform app_private.creer_instantane_recu_public(v_vide);
    raise exception 'La commande vide a été acceptée.';
  exception when sqlstate '22023' then
    null;
  end;
  assert not exists (
    select 1 from app_private.recus_publics_instantanes where commande_id = v_vide
  );

  assert not has_table_privilege('anon', 'app_private.recus_publics_instantanes', 'select');
  assert not has_table_privilege('authenticated', 'app_private.recus_publics_instantanes', 'select');
  assert not has_function_privilege(
    'anon', 'app_private.creer_instantane_recu_public(uuid)', 'execute'
  );
  assert not has_function_privilege(
    'authenticated', 'app_private.creer_instantane_recu_public(uuid)', 'execute'
  );
end
$test$;

rollback;
