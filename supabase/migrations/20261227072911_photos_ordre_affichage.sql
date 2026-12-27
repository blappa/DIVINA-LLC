alter table public.photos_articles
  add column if not exists ordre_affichage integer;

with ordre_initial as (
  select p.id,
    row_number() over (
      partition by p.article_id
      order by (p.chemin = a.image_url) desc nulls last, p.created_at, p.id
    )::integer - 1 as position
  from public.photos_articles p
  join public.articles a on a.id = p.article_id
)
update public.photos_articles p
set ordre_affichage = o.position
from ordre_initial o
where o.id = p.id and p.ordre_affichage is null;

alter table public.photos_articles
  alter column ordre_affichage set default 0,
  alter column ordre_affichage set not null;

create index if not exists photos_articles_ordre_idx
  on public.photos_articles(article_id, ordre_affichage, created_at, id);

create or replace function public.get_photos_article(p_code text)
returns table (chemin text, principale boolean)
language sql stable security invoker set search_path = ''
as $function$
  select p.chemin, coalesce(p.chemin = a.image_url, false)
  from public.photos_articles p
  join public.articles a on a.id = p.article_id
  where a.code = btrim(p_code) and a.actif is true
  order by p.ordre_affichage, p.created_at, p.id
$function$;
revoke all on function public.get_photos_article(text)
  from public, anon, authenticated;
grant execute on function public.get_photos_article(text) to authenticated;

create or replace function public.gerer_photo_article(
  p_code text, p_chemin text, p_action text
)
returns text language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_principale text;
  v_ordre integer;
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
    if p_chemin is null
      or p_chemin !~ '^articles/galerie/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
      or not exists (
        select 1 from storage.objects
        where bucket_id = 'divina-images' and name = p_chemin
          and owner_id = (select auth.uid())::text
      ) then
      raise exception using errcode = '22023', message = 'Photo téléversée introuvable';
    end if;
    select coalesce(max(p.ordre_affichage) + 1, 0) into v_ordre
    from public.photos_articles p where p.article_id = v_article.id;
    insert into public.photos_articles(article_id, chemin, ordre_affichage)
    values (v_article.id, p_chemin, v_ordre);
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
    delete from public.photos_articles
    where article_id = v_article.id and chemin = p_chemin;
    if not found then
      raise exception using errcode = 'P0002', message = 'Photo introuvable';
    end if;
    if v_article.image_url = p_chemin then
      select chemin into v_principale from public.photos_articles
      where article_id = v_article.id
      order by ordre_affichage, created_at, id limit 1;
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
revoke all on function public.gerer_photo_article(text, text, text)
  from public, anon, authenticated;
grant execute on function public.gerer_photo_article(text, text, text)
  to authenticated;

create or replace function public.reordonner_photos_article(
  p_code text,
  p_chemins text[]
)
returns integer language plpgsql security definer set search_path = ''
as $function$
declare
  v_article_id uuid;
  v_nombre integer;
begin
  if (
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    and not (select app_private.est_administrateur_actif())
  ) or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  select a.id into v_article_id from public.articles a
  where a.code = btrim(p_code) and a.actif is true for update;
  if v_article_id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  select count(*) into v_nombre from public.photos_articles p
  where p.article_id = v_article_id;
  if p_chemins is null or cardinality(p_chemins) <> v_nombre
    or (select count(distinct x.chemin) from unnest(p_chemins) as x(chemin)) <> v_nombre
    or exists (
      select 1 from unnest(p_chemins) as x(chemin)
      where not exists (
        select 1 from public.photos_articles p
        where p.article_id = v_article_id and p.chemin = x.chemin
      )
    ) then
    raise exception using errcode = '22023', message = 'Ordre des photos invalide';
  end if;
  update public.photos_articles p
  set ordre_affichage = ordre.ordinalite::integer - 1
  from unnest(p_chemins) with ordinality as ordre(chemin, ordinalite)
  where p.article_id = v_article_id and p.chemin = ordre.chemin;
  return v_nombre;
end
$function$;
revoke all on function public.reordonner_photos_article(text, text[])
  from public, anon, authenticated;
grant execute on function public.reordonner_photos_article(text, text[])
  to authenticated;

create or replace function public.catalogue_public_reordonner_photos(
  p_partage_id uuid,
  p_code_hash text,
  p_article_id uuid,
  p_photo_ids uuid[]
)
returns integer language plpgsql security definer set search_path = ''
as $function$
declare
  v_nombre integer;
begin
  if p_partage_id is null or p_article_id is null or p_code_hash is null
    or p_code_hash !~ '^[0-9a-f]{64}$'
    or not exists (
      select 1 from public.catalogue_liens_editeurs l
      join public.employes e on e.id = l.proprietaire_id
      where l.id = p_partage_id and l.code_hash = p_code_hash
        and l.revoked_at is null and l.expires_at > now()
        and e.actif and e.role = 'PROPRIETAIRE'
    ) then
    raise exception using errcode = 'P0002', message = 'Lien de catalogue invalide ou expiré';
  end if;
  perform 1 from public.articles a
  where a.id = p_article_id and a.actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article indisponible';
  end if;
  select count(*) into v_nombre from public.photos_articles p
  where p.article_id = p_article_id;
  if p_photo_ids is null or cardinality(p_photo_ids) <> v_nombre
    or (select count(distinct x.id) from unnest(p_photo_ids) as x(id)) <> v_nombre
    or exists (
      select 1 from unnest(p_photo_ids) as x(id)
      where not exists (
        select 1 from public.photos_articles p
        where p.article_id = p_article_id and p.id = x.id
      )
    ) then
    raise exception using errcode = '22023', message = 'Ordre des photos invalide';
  end if;
  update public.photos_articles p
  set ordre_affichage = ordre.ordinalite::integer - 1
  from unnest(p_photo_ids) with ordinality as ordre(id, ordinalite)
  where p.article_id = p_article_id and p.id = ordre.id;
  return v_nombre;
end
$function$;
revoke all on function public.catalogue_public_reordonner_photos(
  uuid, text, uuid, uuid[]
) from public, anon, authenticated;
grant execute on function public.catalogue_public_reordonner_photos(
  uuid, text, uuid, uuid[]
) to service_role;
