-- À exécuter avec les migrations dans une transaction annulée.
do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_gestionnaire_auth uuid;
  v_ga uuid := gen_random_uuid();
  v_gb uuid := gen_random_uuid();
  v_ea uuid := gen_random_uuid();
  v_eb uuid := gen_random_uuid();
  v_sa uuid := gen_random_uuid();
  v_sb uuid := gen_random_uuid();
  v_sc uuid := gen_random_uuid();
  v_va uuid := gen_random_uuid();
  v_vb uuid := gen_random_uuid();
  v_vc uuid := gen_random_uuid();
  v_hors uuid := gen_random_uuid();
  v_code_a text := 'TEST-ATTRIBUTION-A-' || gen_random_uuid()::text;
  v_code_b text := 'TEST-ATTRIBUTION-B-' || gen_random_uuid()::text;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_etat jsonb;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values
    (v_ga, 'TEST-' || v_ga::text), (v_gb, 'TEST-' || v_gb::text);
  insert into public.employes(id, prenom, nom, role, groupe_id) values
    (v_ea, 'Test', 'A', 'VENDEUR', v_ga), (v_eb, 'Test', 'B', 'VENDEUR', v_gb);
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, created_at
  ) overriding system value values
    (v_sa, -9223372036854775771, v_owner, v_ga, 1000, v_jour - 1, v_jour + 9, 0, 1000, 10, now() - interval '2 hours'),
    (v_sb, -9223372036854775772, v_owner, v_gb, 1000, v_jour - 1, v_jour + 9, 0, 1000, 10, now() - interval '2 hours'),
    (v_sc, -9223372036854775773, v_owner, v_ga, 1000, v_jour - 1, v_jour + 9, 0, 1000, 10, now() - interval '2 hours');
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_sa, v_code_a, 'Test', 0, 100, 0, 1000, 10, 7, 10, 0, 1000),
    (v_sb, v_code_a, 'Test', 0, 100, 0, 1000, 10, 7, 10, 0, 1000),
    (v_sc, v_code_b, 'Test', 0, 100, 0, 1000, 10, 7, 10, 0, 1000);
  insert into public.ventes(id, vendeuse_id, produit, article_code, qte, total, created_at)
  values
    (v_va, v_ea, 'Test', v_code_a, 1, 100, now() - interval '1 hour'),
    (v_vb, v_eb, 'Test', v_code_a, 1, 200, now() - interval '1 hour'),
    (v_vc, v_ea, 'Test', v_code_b, 1, 300, now() - interval '1 hour'),
    (v_hors, v_eb, 'Test', v_code_b, 1, 400, now() - interval '1 hour');

  if not exists (select 1 from app_private.ventes_simulations where vente_id = v_va and simulation_id = v_sa)
    or not exists (select 1 from app_private.ventes_simulations where vente_id = v_vb and simulation_id = v_sb)
    or not exists (select 1 from app_private.ventes_simulations where vente_id = v_vc and simulation_id = v_sc)
    or exists (select 1 from app_private.ventes_simulations where vente_id = v_hors) then
    raise exception 'Attribution par groupe et article incorrecte';
  end if;
  execute 'set local role authenticated';
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_sa::text;
  execute 'reset role';
  if (v_etat ->> 'ca_realise')::numeric <> 100 or v_etat ->> 'statut_calcul' <> 'EN_COURS' then
    raise exception 'Chiffre d’affaires ou statut de simulation incorrect';
  end if;
  execute 'set local role authenticated';
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_sc::text;
  execute 'reset role';
  if (v_etat ->> 'ca_realise')::numeric <> 300 then
    raise exception 'Ventes d’un autre article comptabilisées';
  end if;

  select auth_user_id into v_gestionnaire_auth from public.employes
  where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  if v_gestionnaire_auth is null then raise exception 'Gestionnaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_gestionnaire_auth::text, true);
  execute 'set local role authenticated';
  begin
    perform public.get_simulations_objectif_statuts();
    raise exception 'Simulations visibles par le gestionnaire';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', v_auth::text, true);

  perform set_config('app_private.synchro_bon_simulation', 'on', true);
  delete from public.simulations_objectif_lignes where simulation_id = v_sa and code = v_code_a;
  perform set_config('app_private.synchro_bon_simulation', '', true);
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_sa::text;
  if (v_etat ->> 'ca_realise')::numeric <> 100 then
    raise exception 'Attribution historique perdue après suppression d’article';
  end if;
  update public.ventes set annulee_le = now() where id = v_va;
  select value into v_etat from public.get_simulations_objectif_statuts() value
  where value ->> 'id' = v_sa::text;
  if (v_etat ->> 'ca_realise')::numeric <> 0 then
    raise exception 'Annulation de vente non déduite';
  end if;
end
$test$;