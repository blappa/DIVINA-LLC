set local role authenticated;
do $test$
declare
  v_article jsonb;
  v_bon jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  begin
    perform public.creer_article_photo_bon_fournisseur(
      '00000000-0000-4000-8000-000000000202', 'Invalide', 2, 3000, 675, 'articles/galerie/autre.jpg');
    raise exception 'Photo non autorisée acceptée';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.creer_article_photo_bon_fournisseur(
      '00000000-0000-4000-8000-000000000202', 'Invalide', 2, 3000, 600, 'articles/galerie/test.jpg');
    raise exception 'Taux périmé accepté';
  exception when object_not_in_prerequisite_state then null;
  end;
  v_article := public.creer_article_photo_bon_fournisseur(
    '00000000-0000-4000-8000-000000000202', 'Nouvel article', 1.234, 3000, 675, 'articles/galerie/test.jpg');
  if (v_article ->> 'quantite')::integer <> 0 or (v_article ->> 'prix_achat')::integer <> 833
    or (v_article ->> 'prix_achat_usd')::numeric <> 1.234 or (v_article ->> 'prix_vente')::integer <> 3000
    or v_article ->> 'image_url' <> 'articles/galerie/test.jpg' then
    raise exception 'Article créé incorrect : %', v_article;
  end if;
  v_bon := public.creer_bon_fournisseur_devise(
    '00000000-0000-4000-8000-000000000202', current_date,
    jsonb_build_array(jsonb_build_object('code', v_article ->> 'code', 'quantite', 2, 'prix_usd', 1.234)), null);
  if (v_bon ->> 'total_devise')::numeric <> 2.468 then raise exception 'Article absent du bon'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  begin
    perform public.creer_article_photo_bon_fournisseur(
      '00000000-0000-4000-8000-000000000202', 'Interdit', 1, 100, 675, 'articles/galerie/test.jpg');
    raise exception 'Création autorisée au gestionnaire';
  exception when insufficient_privilege then null;
  end;
end
$test$;
reset role;
