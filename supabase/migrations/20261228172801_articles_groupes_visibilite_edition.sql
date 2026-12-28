alter table public.articles
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;

create index if not exists articles_groupe_id_idx on public.articles(groupe_id);

create or replace function app_private.article_groupe_visible(p_groupe_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null
    and public.current_employe_id() is not null
    and (p_groupe_id is null or app_private.groupe_visible(p_groupe_id))
$function$;
revoke all on function app_private.article_groupe_visible(uuid)
  from public, anon, authenticated;
grant execute on function app_private.article_groupe_visible(uuid)
  to authenticated;

drop policy if exists articles_groupe_visibilite on public.articles;
create policy articles_groupe_visibilite on public.articles
as restrictive for select to authenticated
using ((select app_private.article_groupe_visible(groupe_id)));

drop policy if exists photos_articles_groupe_visibilite on public.photos_articles;
create policy photos_articles_groupe_visibilite on public.photos_articles
as restrictive for select to authenticated
using (exists (
  select 1 from public.articles a
  where a.id = article_id
    and app_private.article_groupe_visible(a.groupe_id)
));

create or replace function public.get_articles()
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, image_url text, prix_achat_usd numeric
)
language sql stable security definer set search_path = ''
as $function$
  select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    case when public.current_employe_role() in ('PROPRIETAIRE','ADMINISTRATEUR')
      then a.prix_achat end,
    a.image_url,
    case when public.current_employe_role() in ('PROPRIETAIRE','ADMINISTRATEUR')
      then a.prix_achat_usd end
  from public.articles a
  where auth.uid() is not null and public.current_employe_role() is not null
    and a.actif is true and app_private.article_groupe_visible(a.groupe_id)
  order by a.code
$function$;

create or replace function public.get_articles_localisation()
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, prix_achat_usd numeric, image_url text,
  fournisseur_localisation text, fournisseur_nom text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    case when public.current_employe_role() in ('PROPRIETAIRE','ADMINISTRATEUR')
      then a.prix_achat end,
    case when public.current_employe_role() in ('PROPRIETAIRE','ADMINISTRATEUR')
      then a.prix_achat_usd end,
    a.image_url,
    case when f.id is null then null
      when f.localisation = 'CAMEROUN' then 'CAMEROUN'
      else 'ETRANGER' end::text,
    f.nom, a.created_at
  from public.articles a
  left join public.fournisseurs f on f.id = a.fournisseur_id
  where auth.uid() is not null and public.current_employe_role() is not null
    and a.actif is true and app_private.article_groupe_visible(a.groupe_id)
  order by a.created_at desc nulls last, a.code
$function$;

create or replace function public.get_articles_stock(p_archives boolean default false)
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, prix_achat_usd numeric, image_url text,
  fournisseur_id uuid, fournisseur_nom text, fournisseur_localisation text,
  created_at timestamptz, nombre_photos bigint
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or (p_archives and v_role not in ('PROPRIETAIRE','ADMINISTRATEUR')) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
      case when v_role in ('PROPRIETAIRE','ADMINISTRATEUR') then a.prix_achat end,
      case when v_role in ('PROPRIETAIRE','ADMINISTRATEUR') then a.prix_achat_usd end,
      a.image_url, f.id, f.nom, f.localisation, a.created_at,
      (select count(*) from public.photos_articles p where p.article_id = a.id)
    from public.articles a
    left join public.fournisseurs f on f.id = a.fournisseur_id
    where a.actif = not p_archives and not a.supprime_definitivement
      and app_private.article_groupe_visible(a.groupe_id)
    order by a.code;
end
$function$;

create or replace function public.rechercher_article_scan_vente(p_code text)
returns table (code text, nom text, prix_vente integer, quantite integer,
  categorie text, image_url text, actif boolean, supprime_definitivement boolean)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE','GESTIONNAIRE','VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    a.image_url, a.actif, a.supprime_definitivement
  from public.articles a
  where a.code = btrim(p_code)
    and app_private.article_groupe_visible(a.groupe_id);
end
$function$;

create or replace function public.get_articles_groupes()
returns table (code text, groupe_id uuid, groupe_label text, groupe_actif boolean)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    select a.code, a.groupe_id, g.label, coalesce(g.actif, false)
    from public.articles a
    left join public.groupes g on g.id = a.groupe_id
    where a.actif is true and app_private.article_groupe_visible(a.groupe_id)
    order by a.code;
end
$function$;
revoke all on function public.get_articles_groupes() from public, anon, authenticated;
grant execute on function public.get_articles_groupes() to authenticated;

create or replace function public.modifier_article_avec_groupe(
  p_code text,
  p_nom text,
  p_montant numeric,
  p_prix_vente integer,
  p_fournisseur_id uuid,
  p_fournisseur_id_attendu uuid,
  p_taux_attendu numeric,
  p_localisation_attendue text,
  p_groupe_id uuid,
  p_image_url text
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_achat integer;
  v_achat_usd numeric;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true for update;
  if not found or not app_private.article_groupe_visible(v_article.groupe_id) then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_article.fournisseur_id is distinct from p_fournisseur_id_attendu then
    raise exception using errcode = '55000',
      message = 'Le fournisseur a changé. Actualisez l’article.';
  end if;
  if nullif(btrim(p_nom), '') is null or p_montant is null or p_montant < 0
    or p_montant >= 1000000000000 or p_prix_vente is null or p_prix_vente < 0 then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;
  if p_groupe_id is not null and (
    not app_private.article_groupe_visible(p_groupe_id)
    or not exists (select 1 from public.groupes g
      where g.id = p_groupe_id and (g.actif is true or g.id = v_article.groupe_id))
  ) then
    raise exception using errcode = '42501', message = 'Groupe non autorisé ou inactif';
  end if;
  if p_image_url is not null and not exists (
    select 1 from public.photos_articles p
    where p.article_id = v_article.id and p.chemin = p_image_url
  ) then
    raise exception using errcode = '22023', message = 'Photo de l’article introuvable';
  end if;

  if p_fournisseur_id is null then
    if p_localisation_attendue is not null
      or p_montant <> trunc(p_montant) or p_montant > 2147483647 then
      raise exception using errcode = '22023', message = 'Prix d’achat FCFA invalide';
    end if;
    v_achat := p_montant::integer;
    v_achat_usd := null;
  else
    select * into v_fournisseur from public.fournisseurs
    where id = p_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = 'P0002', message = 'Fournisseur introuvable ou inactif';
    end if;
    if v_fournisseur.localisation is distinct from p_localisation_attendue then
      raise exception using errcode = '55000',
        message = 'La localisation du fournisseur a changé. Actualisez la liste.';
    end if;
    v_prix := app_private.calculer_prix_fournisseur(
      p_montant, v_fournisseur.localisation, p_taux_attendu
    );
    v_achat := (v_prix ->> 'fcfa')::integer;
    v_achat_usd := (v_prix ->> 'usd')::numeric;
  end if;

  update public.articles set
    nom = btrim(p_nom),
    prix_achat = v_achat,
    prix_achat_usd = v_achat_usd,
    prix_vente = p_prix_vente,
    fournisseur_id = p_fournisseur_id,
    groupe_id = p_groupe_id,
    image_url = p_image_url,
    updated_at = now()
  where id = v_article.id returning * into v_article;
  return jsonb_build_object(
    'code', v_article.code, 'nom', v_article.nom,
    'prix_vente', v_article.prix_vente, 'quantite', v_article.quantite,
    'categorie', v_article.categorie, 'prix_achat', v_article.prix_achat,
    'prix_achat_usd', v_article.prix_achat_usd, 'image_url', v_article.image_url,
    'fournisseur_localisation', v_fournisseur.localisation,
    'fournisseur_nom', v_fournisseur.nom
  );
end
$function$;
revoke all on function public.modifier_article_avec_groupe(
  text,text,numeric,integer,uuid,uuid,numeric,text,uuid,text
) from public, anon, authenticated;
grant execute on function public.modifier_article_avec_groupe(
  text,text,numeric,integer,uuid,uuid,numeric,text,uuid,text
) to authenticated;

create or replace function app_private.appliquer_articles_import(
  p_articles jsonb,
  p_taux_attendu numeric default null
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_item jsonb;
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_ancienne_localisation text;
  v_code text;
  v_nom text;
  v_image text;
  v_quantite integer;
  v_vente integer;
  v_prix jsonb;
  v_nouveau boolean;
  v_groupe_id uuid;
  v_groupe_label text;
  v_crees integer := 0;
  v_modifies integer := 0;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array'
    or jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023', message = 'Liste d’articles invalide';
  end if;
  if exists (
    select 1 from pg_catalog.jsonb_array_elements(p_articles) as item(value)
    group by nullif(btrim(item.value ->> 'code'), '') having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Codes-barres en double dans le fichier';
  end if;

  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_articles)
    order by btrim(value ->> 'code')
  loop
    v_code := nullif(btrim(v_item ->> 'code'), '');
    if v_code is null then
      raise exception using errcode = '22023', message = 'Code-barres obligatoire';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('articles/import:' || v_code, 0)
    );
    select * into v_article from public.articles where code = v_code for update;
    v_nouveau := not found;
    if not v_nouveau and v_article.actif is not true then
      raise exception using errcode = '55000',
        message = format('L’article %s est archivé : restaurez-le avant import.', v_code);
    end if;
    if not v_nouveau and not app_private.article_groupe_visible(v_article.groupe_id) then
      raise exception using errcode = '42501', message = 'Article non accessible dans votre groupe';
    end if;

    v_groupe_id := case when v_nouveau then null else v_article.groupe_id end;
    if v_item ? 'groupe' then
      v_groupe_label := nullif(btrim(v_item ->> 'groupe'), '');
      v_groupe_id := null;
      if v_groupe_label is not null then
        select count(*) into v_quantite from public.groupes g
        where lower(btrim(g.label)) = lower(v_groupe_label) and g.actif is true
          and app_private.article_groupe_visible(g.id);
        if v_quantite <> 1 then
          raise exception using errcode = '22023',
            message = format('Groupe introuvable, inactif ou inaccessible pour %s.', v_code);
        end if;
        select g.id into v_groupe_id from public.groupes g
        where lower(btrim(g.label)) = lower(v_groupe_label) and g.actif is true
          and app_private.article_groupe_visible(g.id);
      end if;
    end if;

    v_fournisseur := null;
    v_ancienne_localisation := null;
    if not v_nouveau and v_article.fournisseur_id is not null then
      select * into v_fournisseur from public.fournisseurs
      where id = v_article.fournisseur_id for share;
      v_ancienne_localisation := v_fournisseur.localisation;
    end if;
    if nullif(btrim(v_item ->> 'fournisseur'), '') is not null then
      if (select count(*) from public.fournisseurs
          where lower(btrim(nom)) = lower(btrim(v_item ->> 'fournisseur'))
            and actif is true) <> 1 then
        raise exception using errcode = '22023',
          message = format('Fournisseur introuvable ou ambigu pour %s.', v_code);
      end if;
      select * into v_fournisseur from public.fournisseurs
      where lower(btrim(nom)) = lower(btrim(v_item ->> 'fournisseur'))
        and actif is true for share;
    end if;

    v_nom := coalesce(nullif(btrim(v_item ->> 'nom'), ''), v_article.nom);
    if v_item ? 'quantite' then
      if coalesce(v_item ->> 'quantite', '') !~ '^[0-9]+$'
        or (v_item ->> 'quantite')::numeric > 2147483647 then
        raise exception using errcode = '22023',
          message = format('Quantité invalide pour %s.', v_code);
      end if;
      v_quantite := (v_item ->> 'quantite')::integer;
    else
      v_quantite := v_article.quantite;
    end if;
    v_prix := null;
    if v_item ? 'prix_montant' then
      if coalesce(v_item ->> 'prix_montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
        or v_fournisseur.id is null or v_fournisseur.localisation is null
        or v_fournisseur.localisation not in ('CAMEROUN','ETRANGER') then
        raise exception using errcode = '22023',
          message = format('Prix ou fournisseur invalide pour %s.', v_code);
      end if;
      if nullif(v_item ->> 'devise', '') is not null
        and (v_item ->> 'devise') is distinct from
          (case when v_fournisseur.localisation = 'ETRANGER' then 'USD' else 'FCFA' end) then
        raise exception using errcode = '22023',
          message = format('La devise ne correspond pas au fournisseur de %s.', v_code);
      end if;
      v_prix := app_private.calculer_prix_fournisseur(
        (v_item ->> 'prix_montant')::numeric, v_fournisseur.localisation, p_taux_attendu
      );
    elsif not v_nouveau and v_fournisseur.id is distinct from v_article.fournisseur_id
      and v_fournisseur.localisation is distinct from v_ancienne_localisation then
      raise exception using errcode = '22023',
        message = format('Le changement de devise de %s nécessite un prix d’achat.', v_code);
    end if;

    if v_item ? 'prix_vente' then
      if coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$'
        or (v_item ->> 'prix_vente')::numeric > 2147483647 then
        raise exception using errcode = '22023',
          message = format('Prix de vente invalide pour %s.', v_code);
      end if;
      v_vente := (v_item ->> 'prix_vente')::integer;
    else
      v_vente := v_article.prix_vente;
    end if;
    v_image := nullif(btrim(v_item ->> 'image_url'), '');
    if v_image is not null and (
      v_image not like 'articles/import/%'
      or not exists (select 1 from storage.objects where bucket_id = 'divina-images'
        and name = v_image and owner_id = auth.uid()::text)
    ) then
      raise exception using errcode = '22023',
        message = format('Photo importée invalide pour %s.', v_code);
    end if;

    if v_nouveau then
      if v_nom is null or v_quantite is null or v_prix is null
        or v_fournisseur.id is null then
        raise exception using errcode = '22023',
          message = format('Nouvel article %s incomplet : nom, quantité, fournisseur et prix d’achat requis.', v_code);
      end if;
      if v_vente is null then
        if (v_prix ->> 'fcfa')::numeric * 3 > 2147483647 then
          raise exception using errcode = '22003', message = 'Prix de vente trop élevé';
        end if;
        v_vente := (v_prix ->> 'fcfa')::integer * 3;
      end if;
      insert into public.articles (
        code, nom, categorie, quantite, prix_achat, prix_achat_usd,
        prix_vente, fournisseur_id, image_url, groupe_id, actif, updated_at
      ) values (
        v_code, v_nom, coalesce(nullif(btrim(v_item ->> 'categorie'), ''), 'Divers'),
        v_quantite, (v_prix ->> 'fcfa')::integer, (v_prix ->> 'usd')::numeric,
        v_vente, v_fournisseur.id, v_image, v_groupe_id, true, now()
      ) returning * into v_article;
      if v_quantite > 0 then
        insert into public.mouvements_stock (
          article_id, employe_id, type, variation, reference_type, motif
        ) values (v_article.id, v_employe, 'RECEPTION', v_quantite,
          'IMPORT_ARTICLES', format('Stock initial importé pour %s', v_nom));
      end if;
      v_crees := v_crees + 1;
    else
      if v_quantite is distinct from v_article.quantite then
        insert into public.mouvements_stock (
          article_id, employe_id, type, variation, reference_type, motif
        ) values (v_article.id, v_employe, 'AJUSTEMENT',
          v_quantite - v_article.quantite, 'IMPORT_ARTICLES', 'Ajustement par import Excel');
      end if;
      update public.articles set
        nom = v_nom,
        categorie = coalesce(nullif(btrim(v_item ->> 'categorie'), ''), categorie),
        quantite = v_quantite,
        prix_vente = v_vente,
        prix_achat = coalesce((v_prix ->> 'fcfa')::integer, prix_achat),
        prix_achat_usd = coalesce((v_prix ->> 'usd')::numeric, prix_achat_usd),
        fournisseur_id = v_fournisseur.id,
        groupe_id = v_groupe_id,
        updated_at = now()
      where id = v_article.id;
      v_modifies := v_modifies + 1;
    end if;
  end loop;
  return jsonb_build_object('crees', v_crees, 'modifies', v_modifies);
end
$function$;
revoke all on function app_private.appliquer_articles_import(jsonb,numeric)
  from public, anon, authenticated;

notify pgrst, 'reload schema';
