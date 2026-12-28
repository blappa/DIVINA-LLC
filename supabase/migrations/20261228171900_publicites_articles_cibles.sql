alter table public.publicites
  add column if not exists articles_cibles boolean not null default false;

create or replace function public.enregistrer_publicite_avec_cibles(
  p_id uuid,
  p_nom text,
  p_codes text[],
  p_exportee boolean,
  p_nom_client text,
  p_elements_import_manquants jsonb,
  p_photos_client_associees jsonb,
  p_photos_publicite jsonb,
  p_articles_cibles boolean
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_id uuid;
begin
  v_id := public.enregistrer_publicite(
    p_id, p_nom, p_codes, p_exportee, p_nom_client,
    p_elements_import_manquants, p_photos_client_associees,
    p_photos_publicite
  );
  update public.publicites
  set articles_cibles = coalesce(p_articles_cibles, false),
      updated_at = now()
  where id = v_id;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Publicité introuvable ou inaccessible.';
  end if;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_publicite_avec_cibles(
  uuid, text, text[], boolean, text, jsonb, jsonb, jsonb, boolean
)
  from public, anon;
grant execute on function public.enregistrer_publicite_avec_cibles(
  uuid, text, text[], boolean, text, jsonb, jsonb, jsonb, boolean
)
  to authenticated;

create or replace function public.get_donnees_recu_public(
  p_jeton text,
  p_page integer default 0
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_recu app_private.recus_publics_instantanes%rowtype;
  v_statut text;
  v_client jsonb;
  v_prix_reference numeric;
  v_categories text[];
  v_articles_cibles boolean := false;
  v_articles uuid[];
  v_resultat jsonb;
  v_plus boolean;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_page is null or p_page < 0 or p_page > 500 then
    raise exception using errcode = '22023', message = 'Lien invalide.';
  end if;
  select * into v_lien from app_private.publicites_recus p
  where p.jeton = p_jeton and p.revoque_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;
  if v_lien.lectures_debut > now() - interval '1 minute'
    and v_lien.lectures_nombre >= 120 then
    raise exception using errcode = 'P0001',
      message = 'Veuillez patienter avant de réessayer.';
  end if;
  update app_private.publicites_recus
  set lectures_debut = case
        when lectures_debut <= now() - interval '1 minute' then now()
        else lectures_debut
      end,
      lectures_nombre = case
        when lectures_debut <= now() - interval '1 minute' then 1
        else lectures_nombre + 1
      end
  where publicite_id = v_lien.publicite_id;
  if v_lien.commande_id is not null then
    select * into v_recu from app_private.recus_publics_instantanes
    where commande_id = v_lien.commande_id;
    if not found then
      raise exception using errcode = 'P0002', message = 'Reçu indisponible.';
    end if;
    select c.statut, jsonb_build_object(
      'nom', nullif(btrim(coalesce(c.client, '')), ''),
      'telephone', nullif(btrim(coalesce(c.client_telephone, '')), '')
    ) into v_statut, v_client
    from public.commandes_vente c where c.id = v_lien.commande_id;
    select avg((ligne.value ->> 'prix_recu_client')::numeric)
    into v_prix_reference from jsonb_array_elements(v_recu.lignes) ligne(value);
    select array_agg(distinct a.categorie) into v_categories
    from public.commandes_vente_lignes l
    join public.articles a on a.id = l.article_id
    where l.commande_id = v_lien.commande_id;
  else
    select p.articles_cibles,
      array_agg(distinct a.categorie) filter (where a.id is not null),
      avg(a.prix_vente::numeric) filter (where a.id is not null)
    into v_articles_cibles, v_categories, v_prix_reference
    from public.publicites p
    left join public.publicite_articles pa on pa.publicite_id = p.id
    left join public.articles a
      on a.code = pa.article_code and a.groupe_id is null
    where p.id = v_lien.publicite_id
    group by p.articles_cibles;
  end if;

  select array_agg(article.id order by article.rang) into v_articles
  from (
    select a.id, row_number() over (
      order by (exists (
          select 1 from public.publicite_articles pa
          where pa.publicite_id = v_lien.publicite_id and pa.article_code = a.code
        )) desc,
        (a.categorie = any(coalesce(v_categories, array[]::text[]))) desc nulls last,
        (app_private.remise_article(a.id) > 0) desc,
        abs(a.prix_vente::numeric - coalesce(v_prix_reference, a.prix_vente)),
        a.id
    ) as rang
    from public.articles a
    where a.actif is true and a.quantite > 0 and a.groupe_id is null
      and exists (select 1 from public.photos_articles p where p.article_id = a.id)
      and not exists (
        select 1 from public.commandes_vente_lignes l
        where l.commande_id = v_lien.commande_id and l.article_id = a.id
      )
      and (
        v_lien.commande_id is not null
        or not v_articles_cibles
        or exists (
          select 1 from public.publicite_articles pa
          where pa.publicite_id = v_lien.publicite_id
            and pa.article_code = a.code
        )
      )
    order by rang
    limit 21 offset p_page * 20
  ) article;
  v_plus := coalesce(cardinality(v_articles), 0) > 20;
  v_articles := coalesce(v_articles[1:20], array[]::uuid[]);

  insert into app_private.publicite_articles_publics(publicite_id, article_id)
  select v_lien.publicite_id, id from unnest(v_articles) as articles(id)
  on conflict (publicite_id, article_id) do nothing;
  insert into app_private.publicite_photos_publiques(article_public_id, photo_id)
  select ap.id, photo.id
  from app_private.publicite_articles_publics ap
  join public.photos_articles photo on photo.article_id = ap.article_id
  where ap.publicite_id = v_lien.publicite_id and ap.article_id = any(v_articles)
  on conflict (article_public_id, photo_id) do nothing;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ap.id,
    'nom', a.nom,
    'selection', pa.article_code is not null,
    'prix_initial', a.prix_vente,
    'remise_pourcentage', app_private.remise_article(a.id),
    'prix_vente', round(
      a.prix_vente::numeric * (100 - app_private.remise_article(a.id)) / 100
    )::integer,
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', pp.id, 'chemin', photo.chemin,
        'principale', photo.chemin = coalesce(pa.photo_publicite, a.image_url)
      ) order by (photo.chemin = coalesce(pa.photo_publicite, a.image_url)) desc nulls last,
        photo.created_at, photo.id)
      from public.photos_articles photo
      join app_private.publicite_photos_publiques pp
        on pp.photo_id = photo.id and pp.article_public_id = ap.id
      where photo.article_id = a.id
    ), '[]'::jsonb)
  ) order by liste.ordre), '[]'::jsonb)
  into v_resultat
  from unnest(v_articles) with ordinality as liste(article_id, ordre)
  join public.articles a on a.id = liste.article_id
  left join public.publicite_articles pa
    on pa.publicite_id = v_lien.publicite_id and pa.article_code = a.code
  join app_private.publicite_articles_publics ap
    on ap.article_id = a.id and ap.publicite_id = v_lien.publicite_id;

  return jsonb_build_object(
    'promotion_active', exists (
      select 1 from public.promotions p
      where p.actif is true
        and (p.debut is null or p.debut <= now())
        and (p.fin is null or p.fin > now())
    ),
    'client', v_client,
    'recu', jsonb_build_object(
      'type', case when v_lien.commande_id is null then 'publicite' else 'recu' end,
      'reference', v_recu.reference,
      'cree_le', v_recu.cree_le,
      'statut', v_statut,
      'montant_reel_encaisse', v_recu.montant_reel_encaisse,
      'frais_livraison', v_recu.frais_livraison,
      'total_reel_encaisse', v_recu.total_reel_encaisse,
      'lignes', coalesce(v_recu.lignes, '[]'::jsonb)
    ),
    'articles', v_resultat,
    'page', p_page,
    'plus', v_plus
  );
end
$function$;

notify pgrst, 'reload schema';
