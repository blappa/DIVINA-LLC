alter table public.articles
  alter column prix_achat_usd type numeric(18, 6);

create or replace function public.definir_prix_achat_usd(p_code text, p_prix numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_prix is not null and
    (p_prix < 0 or p_prix <> round(p_prix, 6) or p_prix >= 1000000000000) then
    raise exception using errcode = '22023', message = 'Prix USD invalide';
  end if;
  update public.articles set prix_achat_usd = p_prix, updated_at = now()
  where code = btrim(p_code) and actif is true;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
end
$function$;

create function public.importer_articles_usd(
  p_articles jsonb, p_fournisseur_id uuid, p_taux numeric
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_articles jsonb;
  v_item jsonb;
  v_usd numeric;
  v_achat numeric;
  v_count integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or p_taux <> round(p_taux, 6)
    or p_taux > 1000000000 then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array'
    or jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023', message = 'Liste d’articles invalide';
  end if;
  v_articles := '[]'::jsonb;
  for v_item in select value from pg_catalog.jsonb_array_elements(p_articles)
  loop
    if coalesce(v_item ->> 'prix_achat_usd', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
      raise exception using errcode = '22023', message = 'Prix unitaire USD invalide';
    end if;
    v_usd := (v_item ->> 'prix_achat_usd')::numeric;
    if v_usd >= 1000000000000 then
      raise exception using errcode = '22003', message = 'Prix USD trop élevé';
    end if;
    v_achat := round(v_usd * p_taux);
    if v_achat * 3 > 2147483647 then
      raise exception using errcode = '22003', message = 'Prix converti trop élevé';
    end if;
    v_articles := v_articles || jsonb_build_array(v_item || jsonb_build_object(
      'prix_achat', v_achat, 'prix_vente', v_achat * 3, 'prix_achat_usd', null
    ));
  end loop;
  v_count := public.importer_articles(v_articles, p_fournisseur_id);
  update public.articles as a
  set prix_achat_usd = (item.value ->> 'prix_achat_usd')::numeric
  from pg_catalog.jsonb_array_elements(p_articles) as item(value)
  where a.code = btrim(item.value ->> 'code');
  return v_count;
end
$function$;
revoke all on function public.importer_articles_usd(jsonb, uuid, numeric)
  from public, anon, authenticated;
grant execute on function public.importer_articles_usd(jsonb, uuid, numeric)
  to authenticated;

create function public.actualiser_prix_articles_usd(p_taux numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_modifies integer;
  v_sans_usd integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or p_taux <> round(p_taux, 6)
    or p_taux > 1000000000 then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  perform 1 from public.articles where actif is true order by id for update;
  if exists (
    select 1 from public.articles
    where actif is true and prix_achat_usd is not null
      and round(prix_achat_usd * p_taux) * 3 > 2147483647
  ) then
    raise exception using errcode = '22003', message = 'Un prix converti est trop élevé';
  end if;
  update public.articles
  set prix_achat = round(prix_achat_usd * p_taux)::integer,
      prix_vente = (round(prix_achat_usd * p_taux) * 3)::integer,
      updated_at = now()
  where actif is true and prix_achat_usd is not null;
  get diagnostics v_modifies = row_count;
  select count(*) into v_sans_usd from public.articles
  where actif is true and prix_achat_usd is null;
  return jsonb_build_object('modifies', v_modifies, 'sans_usd', v_sans_usd);
end
$function$;
revoke all on function public.actualiser_prix_articles_usd(numeric)
  from public, anon, authenticated;
grant execute on function public.actualiser_prix_articles_usd(numeric)
  to authenticated;

create table public.photos_articles (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles(id) on delete cascade,
  chemin text not null,
  created_at timestamptz not null default now(),
  unique (article_id, chemin)
);
alter table public.photos_articles enable row level security;
revoke all on public.photos_articles from public, anon, authenticated;
grant select on public.photos_articles to authenticated;
create policy photos_articles_read on public.photos_articles
  for select to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'));

create function public.get_photos_article(p_code text)
returns table (chemin text, principale boolean)
language sql
stable
security invoker
set search_path = ''
as $function$
  select p.chemin, coalesce(p.chemin = a.image_url, false)
  from public.photos_articles as p
  join public.articles as a on a.id = p.article_id
  where a.code = btrim(p_code) and a.actif is true
  order by (p.chemin = a.image_url) desc nulls last, p.created_at, p.id
$function$;
revoke all on function public.get_photos_article(text)
  from public, anon, authenticated;
grant execute on function public.get_photos_article(text) to authenticated;

insert into public.photos_articles(article_id, chemin)
select id, image_url from public.articles
where image_url is not null and btrim(image_url) <> '';

create function public.synchroniser_photo_principale_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.image_url is not null and btrim(new.image_url) <> '' then
    insert into public.photos_articles(article_id, chemin)
    values (new.id, new.image_url) on conflict (article_id, chemin) do nothing;
  end if;
  return new;
end
$function$;
revoke all on function public.synchroniser_photo_principale_article()
  from public, anon, authenticated;
create trigger synchroniser_photo_principale_article
  after insert or update of image_url on public.articles
  for each row execute function public.synchroniser_photo_principale_article();

create function public.gerer_photo_article(p_code text, p_chemin text, p_action text)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_principale text;
begin
  if coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire et au gestionnaire';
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
    if not exists (select 1 from public.photos_articles where article_id = v_article.id and chemin = p_chemin) then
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
revoke all on function public.gerer_photo_article(text, text, text)
  from public, anon, authenticated;
grant execute on function public.gerer_photo_article(text, text, text)
  to authenticated;

create function public.modifier_details_article(
  p_code text, p_nom text, p_prix_achat integer, p_prix_vente integer,
  p_prix_achat_usd numeric
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_nom), '') is null or p_prix_achat is null
    or p_prix_achat < 0 or p_prix_vente is null or p_prix_vente < 0
    or (p_prix_achat_usd is not null and
      (p_prix_achat_usd < 0 or p_prix_achat_usd <> round(p_prix_achat_usd, 6)
        or p_prix_achat_usd >= 1000000000000)) then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;
  update public.articles set nom = btrim(p_nom), prix_achat = p_prix_achat,
    prix_vente = p_prix_vente, prix_achat_usd = p_prix_achat_usd, updated_at = now()
  where code = btrim(p_code) and actif is true returning * into v_article;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  return jsonb_build_object(
    'code', v_article.code, 'nom', v_article.nom, 'prix_vente', v_article.prix_vente,
    'quantite', v_article.quantite, 'categorie', v_article.categorie,
    'prix_achat', v_article.prix_achat, 'image_url', v_article.image_url,
    'prix_achat_usd', v_article.prix_achat_usd
  );
end
$function$;
revoke all on function public.modifier_details_article(text, text, integer, integer, numeric)
  from public, anon, authenticated;
grant execute on function public.modifier_details_article(text, text, integer, integer, numeric)
  to authenticated;

create policy photos_articles_manager_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'divina-images'
    and name ~ '^articles/galerie/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
    and public.current_employe_role() = 'GESTIONNAIRE'
  );