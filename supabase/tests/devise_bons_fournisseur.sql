set local role authenticated;
do $test$
declare
  v_usd jsonb;
  v_fcfa jsonb;
  v_ligne jsonb;
  v_id uuid;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  begin
    perform public.creer_bon_fournisseur_devise(
      '00000000-0000-4000-8000-000000000201', current_date,
      '[{"code":"A","quantite":2,"prix_usd":"1.234"}]'::jsonb, null);
    raise exception 'Un fournisseur sans localisation a été accepté';
  exception when invalid_parameter_value then null;
  end;
  perform public.definir_taux_change_usd(600);
  v_usd := public.creer_bon_fournisseur_devise(
    '00000000-0000-4000-8000-000000000202', current_date,
    '[{"code":"A","quantite":2,"prix_usd":"1.234"}]'::jsonb, null);
  if v_usd ->> 'devise' <> 'USD' or (v_usd ->> 'total_devise')::numeric <> 2.468 then
    raise exception 'Total USD incorrect : %', v_usd;
  end if;
  v_fcfa := public.creer_bon_fournisseur_devise(
    '00000000-0000-4000-8000-000000000203', current_date,
    '[{"code":"A","quantite":2,"prix_usd":"1.234"}]'::jsonb, 600);
  if v_fcfa ->> 'devise' <> 'FCFA' or (v_fcfa ->> 'total_devise')::numeric <> 1480 then
    raise exception 'Total FCFA incorrect : %', v_fcfa;
  end if;
  v_id := (v_usd ->> 'id')::uuid;
  perform public.definir_taux_change_usd(700);
  select value into v_ligne from public.get_lignes_bon_fournisseur_devise(v_id) as value;
  if (v_ligne ->> 'prix_devise')::numeric <> 1.234 then
    raise exception 'Prix historique modifié';
  end if;
  begin
    perform public.creer_bon_fournisseur_devise(
      '00000000-0000-4000-8000-000000000203', current_date,
      '[{"code":"A","quantite":1,"prix_usd":"1.234"}]'::jsonb, 600);
    raise exception 'Taux périmé accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.creer_bon_fournisseur_devise(
      '00000000-0000-4000-8000-000000000202', current_date,
      '[{"code":"A","quantite":1,"prix_usd":"2"}]'::jsonb, null);
    raise exception 'Prix périmé accepté';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_bon_fournisseur_devise(
      '00000000-0000-4000-8000-000000000202', current_date,
      '[{"code":"B","quantite":1,"prix_usd":"0"}]'::jsonb, null);
    raise exception 'Article sans prix USD accepté';
  exception when invalid_parameter_value then null;
  end;
  perform public.importer_articles_usd('[]'::jsonb, '00000000-0000-4000-8000-000000000202', 650);
  if public.get_taux_change_usd() <> 650 then raise exception 'Taux import non conservé'; end if;
  perform public.actualiser_prix_articles_usd(675);
  if public.get_taux_change_usd() <> 675 then raise exception 'Taux actualisation non conservé'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  select value into v_ligne from public.get_lignes_bon_fournisseur_devise(v_id) as value;
  if v_ligne ->> 'prix_devise' is not null then
    raise exception 'Prix exposé au gestionnaire';
  end if;
  begin
    perform public.definir_taux_change_usd(1);
    raise exception 'Modification du taux autorisée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;
