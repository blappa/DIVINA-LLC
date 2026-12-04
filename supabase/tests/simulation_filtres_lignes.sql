do $test$
declare
  v_auth uuid;
  v_id uuid;
  v_lignes jsonb := '[
    {"code":"TEST-SIM-A","produit":"A","prix_achat":40,"prix_vente":100,"stock":1,"part_cible":500,"quantite":5,"par_semaine":1.13,"a_commander":4},
    {"code":"TEST-SIM-B","produit":"B","prix_achat":50,"prix_vente":200,"stock":0,"part_cible":500,"quantite":3,"par_semaine":0.68,"a_commander":3}
  ]'::jsonb;
  v_remplacement jsonb := '[
    {"code":"TEST-SIM-A","produit":"A","prix_achat":40,"prix_vente":100,"stock":1,"part_cible":500,"a_commander":4},
    {"code":"TEST-SIM-C","produit":"C","prix_achat":60,"prix_vente":250,"stock":0,"part_cible":500,"a_commander":2}
  ]'::jsonb;
begin
  select auth_user_id into v_auth from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, prix_achat_usd)
  values ('TEST-SIM-A', 'A', 100, 40, 1, 1.5),
         ('TEST-SIM-B', 'B', 200, 50, 0, 1.5),
         ('TEST-SIM-C', 'C', 250, 60, 0, 1.5);
  v_id := public.enregistrer_simulation_avec_criteres(
    null, 1000, '2026-01-01', '2026-01-31', 350, 1100, 8,
    v_lignes, '{"prix_min":"1.25","devise":"USD"}'::jsonb
  );
  if (select criteres_selection ->> 'prix_min' from public.simulations_objectif where id = v_id) <> '1.25' then
    raise exception 'Les critères ne sont pas enregistrés';
  end if;
  update public.articles set prix_achat_usd = null where code = 'TEST-SIM-C';
  begin
    perform public.remplacer_lignes_simulation_objectif(v_id, v_remplacement);
    raise exception 'Le prix USD manquant doit exclure le remplacement';
  exception when invalid_parameter_value then null;
  end;
  update public.articles set prix_achat_usd = 1.5 where code = 'TEST-SIM-C';
  perform public.remplacer_lignes_simulation_objectif(v_id, v_remplacement);
  if (select count(*) from public.simulations_objectif_lignes where simulation_id = v_id) <> 2
    or not exists (select 1 from public.simulations_objectif_lignes
      where simulation_id = v_id and code = 'TEST-SIM-C' and quantite = 2 and cout_total = 120)
    or (select revenu_prevu_total from public.simulations_objectif where id = v_id) <> 1000 then
    raise exception 'Remplacement ou totaux incorrects';
  end if;
  begin
    perform public.remplacer_lignes_simulation_objectif(v_id, v_remplacement || (v_remplacement -> 0));
    raise exception 'Un doublon a été accepté';
  exception when invalid_parameter_value then null;
  end;
  if (select count(*) from public.simulations_objectif_lignes where simulation_id = v_id) <> 2 then
    raise exception 'Une erreur a modifié les lignes';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000000', true);
  begin
    perform public.remplacer_lignes_simulation_objectif(v_id, v_remplacement);
    raise exception 'Modification non autorisée acceptée';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  perform public.marquer_simulation_bon_cree(v_id);
  begin
    perform public.remplacer_lignes_simulation_objectif(v_id, v_remplacement);
    raise exception 'Modification de simulation verrouillée acceptée';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$test$;
