do $test$
declare
  v_result jsonb;
  v_photo text;
begin
  perform set_config('test.role', 'PROPRIETAIRE', true);
  if public.importer_articles_usd(
    '[{"code":"001","nom":"Test","quantite":2,"prix_achat_usd":"1.234","image_url":"articles/import/test.jpg"}]'::jsonb,
    '00000000-0000-0000-0000-000000000001', 600
  ) <> 1 then
    raise exception 'Import incorrect';
  end if;
  if not exists (
    select 1 from public.articles
    where code = '001' and prix_achat_usd = 1.234 and prix_achat = 740
      and prix_vente = 2220
  ) then
    raise exception 'Conversion USD incorrecte';
  end if;
  if not exists (
    select 1 from public.photos_articles where chemin = 'articles/import/test.jpg'
  ) then
    raise exception 'Photo importée absente de la galerie';
  end if;
  begin
    perform public.importer_articles_usd(
      '[{"code":"002","nom":"Valide","quantite":1,"prix_achat_usd":"1"},{"code":"001","nom":"Doublon","quantite":1,"prix_achat_usd":"1"}]'::jsonb,
      '00000000-0000-0000-0000-000000000001', 600
    );
    raise exception 'Un doublon aurait dû être refusé';
  exception when unique_violation then null;
  end;
  if exists (select 1 from public.articles where code = '002') then
    raise exception 'Import non atomique';
  end if;
  begin
    perform public.importer_articles_usd(
      '[{"code":"003","nom":"Trop cher","quantite":1,"prix_achat_usd":"999999999"}]'::jsonb,
      '00000000-0000-0000-0000-000000000001', 600
    );
    raise exception 'Un dépassement aurait dû être refusé';
  exception when numeric_value_out_of_range then null;
  end;
  insert into public.articles(code, nom, categorie, prix_achat, prix_vente, quantite, actif)
  values ('sans-usd', 'Sans prix USD', 'Divers', 10, 30, 0, true);
  v_result := public.actualiser_prix_articles_usd(650);
  if (v_result ->> 'modifies')::integer <> 1
    or (v_result ->> 'sans_usd')::integer <> 1
    or not exists (select 1 from public.articles
      where code = '001' and prix_achat = 802 and prix_vente = 2406)
    or not exists (select 1 from public.articles
      where code = 'sans-usd' and prix_achat = 10 and prix_vente = 30) then
    raise exception 'Actualisation incorrecte : %', v_result;
  end if;
  perform public.modifier_details_article('001', 'Modifié', 800, 2400, 1.234567);
  if not exists (
    select 1 from public.articles where code = '001'
      and prix_achat_usd = 1.234567 and image_url = 'articles/import/test.jpg'
  ) then
    raise exception 'Modification ou conservation de photo incorrecte';
  end if;
  begin
    perform public.modifier_details_article('001', 'Non enregistré', 1, 3, 1.1234567);
    raise exception 'Précision excessive acceptée';
  exception when invalid_parameter_value then null;
  end;
  if (select nom from public.articles where code = '001') <> 'Modifié' then
    raise exception 'Modification non atomique';
  end if;
  insert into storage.objects(bucket_id, name, owner_id)
  values ('divina-images', 'articles/galerie/test.png', auth.uid()::text);
  perform set_config('test.role', 'GESTIONNAIRE', true);
  perform public.gerer_photo_article('001', 'articles/galerie/test.png', 'ajouter');
  perform public.gerer_photo_article('001', 'articles/galerie/test.png', 'principale');
  select image_url into v_photo from public.articles where code = '001';
  if v_photo <> 'articles/galerie/test.png' then
    raise exception 'Photo principale non actualisée';
  end if;
  perform public.gerer_photo_article('001', 'articles/galerie/test.png', 'retirer');
  if not exists (select 1 from storage.objects where name = 'articles/galerie/test.png')
    or exists (select 1 from public.photos_articles where chemin = 'articles/galerie/test.png')
    or (select image_url from public.articles where code = '001') <> 'articles/import/test.jpg' then
    raise exception 'Retrait de photo incorrect';
  end if;
  begin
    perform public.actualiser_prix_articles_usd(600);
    raise exception 'Un gestionnaire ne peut pas actualiser les prix';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_details_article('001', 'Interdit', 1, 3, 1);
    raise exception 'Un gestionnaire ne peut pas modifier les prix';
  exception when insufficient_privilege then null;
  end;
  perform set_config('test.role', 'VENDEUR', true);
  begin
    perform public.gerer_photo_article('001', 'articles/import/test.jpg', 'retirer');
    raise exception 'Un vendeur ne peut pas modifier la galerie';
  exception when insufficient_privilege then null;
  end;
end
$test$;
