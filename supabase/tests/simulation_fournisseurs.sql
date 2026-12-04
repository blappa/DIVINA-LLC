do $test$
declare
  v_id uuid;
  v_old_id uuid;
  v_name text;
  v_lignes jsonb := '[{"code":"001","produit":"Article","prix_achat":80,"prix_vente":200,"stock":1,"part_cible":300,"quantite":2,"par_semaine":1.5,"a_commander":1,"fournisseur_id_snapshot":"00000000-0000-0000-0000-000000000001","fournisseur_nom_snapshot":"Nom initial"}]'::jsonb;
begin
  perform set_config('test.role', 'PROPRIETAIRE', true);
  if (select count(*) from public.fournisseurs_articles_simulation()) <> 2 then
    raise exception 'La liste des fournisseurs est incorrecte';
  end if;
  v_id := public.enregistrer_simulation_objectif(
    null, 300, '2026-01-01', '2026-01-31', 160, 400, 2, v_lignes
  );
  select fournisseur_nom_snapshot into v_name
  from public.simulations_objectif_lignes where simulation_id = v_id;
  if v_name is distinct from 'Nom initial' then
    raise exception 'Le fournisseur affiché doit être conservé';
  end if;

  v_old_id := public.enregistrer_simulation_objectif(
    null, 300, '2026-01-01', '2026-01-31', 160, 400, 2,
    v_lignes - 0 || jsonb_build_array((v_lignes -> 0) - 'fournisseur_id_snapshot' - 'fournisseur_nom_snapshot')
  );
  select fournisseur_nom_snapshot into v_name
  from public.simulations_objectif_lignes where simulation_id = v_old_id;
  if v_name is distinct from 'Fournisseur actuel' then
    raise exception 'L’ancien client doit enregistrer le fournisseur actuel';
  end if;
  update public.fournisseurs set nom = 'Nouveau nom';
  update public.simulations_objectif_lignes set prix_achat = 90 where simulation_id = v_id;
  select fournisseur_nom_snapshot into v_name
  from public.simulations_objectif_lignes where simulation_id = v_id;
  if v_name is distinct from 'Nom initial' then
    raise exception 'Le fournisseur enregistré ne doit pas changer';
  end if;

  perform set_config('test.role', 'GESTIONNAIRE', true);
  begin
    perform public.fournisseurs_articles_simulation();
    raise exception 'Le gestionnaire ne doit pas accéder aux fournisseurs du rapport';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enregistrer_simulation_objectif(
      null, 300, '2026-01-01', '2026-01-31', 160, 400, 2, v_lignes
    );
    raise exception 'Le gestionnaire ne doit pas enregistrer une simulation';
  exception when insufficient_privilege then null;
  end;
end
$test$;
