create policy photos_articles_admin_read on public.photos_articles
  for select to authenticated
  using ((select app_private.est_administrateur_actif()));

create policy divina_images_admin_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'divina-images'
    and (storage.foldername(name))[1] = 'articles'
    and (select app_private.est_administrateur_actif())
  );

create policy divina_images_admin_insert_galerie on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'divina-images'
    and name ~ '^articles/galerie/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
    and (select app_private.est_administrateur_actif())
  );

create or replace function public.gerer_photo_article(
  p_code text, p_chemin text, p_action text
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_principale text;
begin
  if (
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    and not (select app_private.est_administrateur_actif())
  ) or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire, au gestionnaire et à l’administrateur';
  end if;
  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true for update;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if p_action = 'ajouter' then
    if p_chemin is null or p_chemin !~ '^articles/galerie/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
      or not exists (
        select 1 from storage.objects where bucket_id = 'divina-images'
          and name = p_chemin and owner_id = (select auth.uid())::text
      ) then
      raise exception using errcode = '22023', message = 'Photo téléversée introuvable';
    end if;
    insert into public.photos_articles(article_id, chemin)
    values (v_article.id, p_chemin);
    if v_article.image_url is null then
      update public.articles set image_url = p_chemin, updated_at = now()
      where id = v_article.id;
    end if;
  elsif p_action = 'principale' then
    if not exists (
      select 1 from public.photos_articles
      where article_id = v_article.id and chemin = p_chemin
    ) then
      raise exception using errcode = 'P0002', message = 'Photo introuvable';
    end if;
    update public.articles set image_url = p_chemin, updated_at = now()
    where id = v_article.id;
  elsif p_action = 'retirer' then
    delete from public.photos_articles where article_id = v_article.id and chemin = p_chemin;
    if not found then
      raise exception using errcode = 'P0002', message = 'Photo introuvable';
    end if;
    if v_article.image_url = p_chemin then
      select chemin into v_principale from public.photos_articles
      where article_id = v_article.id order by created_at, id limit 1;
      update public.articles set image_url = v_principale, updated_at = now()
      where id = v_article.id;
    end if;
  else
    raise exception using errcode = '22023', message = 'Action photo invalide';
  end if;
  select image_url into v_principale from public.articles where id = v_article.id;
  return v_principale;
end
$function$;