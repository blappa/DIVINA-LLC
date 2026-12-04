alter table public.articles
  add column if not exists prix_achat_usd numeric(12, 2)
  check (prix_achat_usd is null or prix_achat_usd >= 0);

drop function if exists public.get_articles();
create function public.get_articles()
returns table (
  code text,
  nom text,
  prix_vente integer,
  quantite integer,
  categorie text,
  prix_achat integer,
  image_url text,
  prix_achat_usd numeric
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    a.code,
    a.nom,
    a.prix_vente,
    a.quantite,
    a.categorie,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat
      else null
    end,
    a.image_url,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat_usd
      else null
    end
  from public.articles as a
  where public.current_employe_role() is not null
    and a.actif is true
  order by a.code
$function$;
revoke all on function public.get_articles() from public, anon, authenticated;
grant execute on function public.get_articles() to authenticated;

create or replace function public.definir_prix_achat_usd(
  p_code text,
  p_prix numeric
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_prix is not null and p_prix < 0 then
    raise exception using errcode = '22023',
      message = 'Le prix d’achat en dollars est invalide';
  end if;
  update public.articles
  set prix_achat_usd = round(p_prix, 2),
      updated_at = now()
  where code = btrim(p_code) and actif is true;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
end
$function$;
revoke all on function public.definir_prix_achat_usd(text, numeric)
  from public, anon, authenticated;
grant execute on function public.definir_prix_achat_usd(text, numeric)
  to authenticated;

create or replace function public.importer_articles(
  p_articles jsonb
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_item jsonb;
  v_code text;
  v_nom text;
  v_image_url text;
  v_quantite integer;
  v_prix_achat integer;
  v_prix_vente integer;
  v_prix_usd numeric;
  v_count integer := 0;
  v_article_id uuid;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'Le fichier Excel doit contenir une liste d’articles';
  end if;
  if jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023',
      message = 'Le fichier ne contient aucun article';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_articles) as item(value)
    group by nullif(btrim(item.value ->> 'code'), '')
    having count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Le fichier contient des codes-barres en double';
  end if;

  for v_item in select value from jsonb_array_elements(p_articles)
  loop
    v_code := nullif(btrim(v_item ->> 'code'), '');
    v_nom := nullif(btrim(v_item ->> 'nom'), '');
    if v_code is null or v_nom is null
      or coalesce(v_item ->> 'quantite', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$' then
      raise exception using errcode = '22023',
        message = 'Un article contient un code, un nom, une quantité ou un prix invalide';
    end if;
    if nullif(btrim(coalesce(v_item ->> 'prix_achat_usd', '')), '') is not null
      and (v_item ->> 'prix_achat_usd') !~ '^[0-9]+(\.[0-9]{1,2})?$' then
      raise exception using errcode = '22023',
        message = format('Prix d’achat en dollars invalide pour %s', v_nom);
    end if;
    v_quantite := (v_item ->> 'quantite')::integer;
    v_prix_achat := (v_item ->> 'prix_achat')::integer;
    v_prix_vente := (v_item ->> 'prix_vente')::integer;
    v_prix_usd := nullif(btrim(coalesce(v_item ->> 'prix_achat_usd', '')), '')::numeric;
    v_image_url := nullif(btrim(v_item ->> 'image_url'), '');
    if v_image_url is not null
      and v_image_url not like 'articles/import/%' then
      raise exception using errcode = '22023',
        message = 'Le chemin de stockage d’une image importée est invalide';
    end if;
    if exists (
      select 1 from public.articles as a where a.code = v_code
    ) then
      raise exception using errcode = '23505',
        message = format('Le code-barres %s existe déjà', v_code);
    end if;

    insert into public.articles (
      code, nom, categorie, prix_achat, prix_achat_usd, prix_vente, quantite,
      image_url, actif, updated_at
    )
    values (
      v_code, v_nom, 'Divers', v_prix_achat, v_prix_usd, v_prix_vente,
      v_quantite, v_image_url, true, now()
    )
    returning id into v_article_id;

    if v_quantite > 0 then
      insert into public.mouvements_stock (
        article_id, employe_id, type, variation, reference_type, motif
      )
      values (
        v_article_id,
        v_employe_id,
        'RECEPTION',
        v_quantite,
        'IMPORT_ARTICLES',
        format('Stock initial importé pour %s', v_nom)
      );
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end
$function$;

revoke all on function public.importer_articles(jsonb)
  from public, anon, authenticated;
grant execute on function public.importer_articles(jsonb)
  to authenticated;
