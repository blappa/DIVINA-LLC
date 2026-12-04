create function app_private.calculer_prix_fournisseur(
  p_montant numeric, p_localisation text, p_taux_attendu numeric
)
returns jsonb language plpgsql security invoker set search_path = ''
as $function$
declare
  v_taux numeric;
  v_achat numeric;
  v_usd numeric;
begin
  if p_montant is null or p_montant < 0
    or p_montant <> round(p_montant, 6)
    or p_montant >= 1000000000000 then
    raise exception using errcode = '22023', message = 'Prix d’achat invalide';
  end if;
  select taux into v_taux from app_private.taux_change_usd where id for share;
  if v_taux is null or v_taux is distinct from p_taux_attendu then
    raise exception using errcode = '55000',
      message = 'Le taux global est absent ou a changé. Actualisez le taux.';
  end if;
  if p_localisation = 'ETRANGER' then
    v_usd := p_montant;
    v_achat := round(p_montant * v_taux);
  else
    if p_montant <> round(p_montant) then
      raise exception using errcode = '22023',
        message = 'Le prix FCFA doit être un nombre entier';
    end if;
    v_achat := p_montant;
    v_usd := round(p_montant / v_taux, 6);
  end if;
  if v_achat > 2147483647 or v_usd >= 1000000000000 then
    raise exception using errcode = '22003', message = 'Prix converti trop élevé';
  end if;
  return jsonb_build_object('fcfa', v_achat::integer, 'usd', v_usd);
end
$function$;
revoke all on function app_private.calculer_prix_fournisseur(numeric, text, numeric)
  from public, anon, authenticated;

create function public.get_articles_localisation()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(p) || jsonb_build_object(
    'fournisseur_localisation', f.localisation
  )
  from public.get_articles() as p
  join public.articles as a on a.code = p.code
  left join public.fournisseurs as f on f.id = a.fournisseur_id
  order by p.code
$function$;
revoke all on function public.get_articles_localisation() from public, anon, authenticated;
grant execute on function public.get_articles_localisation() to authenticated;

create function public.creer_article_devise(
  p_code text, p_description text, p_fournisseur_id uuid,
  p_montant numeric, p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_article jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if v_fournisseur.localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez le fournisseur';
  end if;
  if exists (select 1 from public.fournisseurs
    where nom = v_fournisseur.nom and actif is true and id <> v_fournisseur.id) then
    raise exception using errcode = '22023', message = 'Plusieurs fournisseurs portent ce nom ; renommez-les avant de créer un article';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_fournisseur.localisation, p_taux_attendu
  );
  v_article := public.creer_article(
    p_code, p_description, (v_prix ->> 'fcfa')::integer, v_fournisseur.nom
  );
  update public.articles
  set fournisseur_id = v_fournisseur.id,
      prix_achat_usd = (v_prix ->> 'usd')::numeric
  where code = v_article ->> 'code';
  return v_article || jsonb_build_object(
    'prix_achat_usd', (v_prix ->> 'usd')::numeric,
    'fournisseur_localisation', v_fournisseur.localisation
  );
end
$function$;
revoke all on function public.creer_article_devise(text, text, uuid, numeric, numeric, text)
  from public, anon, authenticated;
grant execute on function public.creer_article_devise(text, text, uuid, numeric, numeric, text)
  to authenticated;

create function public.modifier_details_article_devise(
  p_code text, p_nom text, p_montant numeric, p_prix_vente integer,
  p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_fournisseur_id uuid;
  v_prix jsonb;
  v_resultat jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select a.fournisseur_id into v_fournisseur_id
  from public.articles as a
  where a.code = btrim(p_code) and a.actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_fournisseur_id is not null then
    select localisation into v_localisation
    from public.fournisseurs where id = v_fournisseur_id for share;
  end if;
  if v_localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez l’article';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_localisation, p_taux_attendu
  );
  v_resultat := public.modifier_details_article(
    p_code, p_nom, (v_prix ->> 'fcfa')::integer,
    p_prix_vente, (v_prix ->> 'usd')::numeric
  );
  return v_resultat || jsonb_build_object('fournisseur_localisation', v_localisation);
end
$function$;
revoke all on function public.modifier_details_article_devise(text, text, numeric, integer, numeric, text)
  from public, anon, authenticated;
grant execute on function public.modifier_details_article_devise(text, text, numeric, integer, numeric, text)
  to authenticated;

create function public.enregistrer_approvisionnement_devise(
  p_code text, p_quantite integer, p_fournisseur_id uuid, p_date text,
  p_montant numeric, p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_resultat jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for share;
  if not found then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if v_fournisseur.localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez le fournisseur';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_fournisseur.localisation, p_taux_attendu
  );
  v_resultat := public.enregistrer_approvisionnement(
    p_code, p_quantite, v_fournisseur.nom, p_date,
    (v_prix ->> 'fcfa')::integer, null
  );
  update public.articles
  set fournisseur_id = v_fournisseur.id, prix_achat_usd = (v_prix ->> 'usd')::numeric
  where code = p_code;
  return v_resultat || jsonb_build_object(
    'prix_achat_usd', (v_prix ->> 'usd')::numeric,
    'fournisseur_localisation', v_fournisseur.localisation
  );
end
$function$;
revoke all on function public.enregistrer_approvisionnement_devise(text, integer, uuid, text, numeric, numeric, text)
  from public, anon, authenticated;
grant execute on function public.enregistrer_approvisionnement_devise(text, integer, uuid, text, numeric, numeric, text)
  to authenticated;

create function public.creer_article_photo_bon_devise(
  p_fournisseur_id uuid, p_nom text, p_montant numeric, p_prix_vente integer,
  p_taux_attendu numeric, p_localisation_attendue text, p_photo text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_nom_fournisseur text;
  v_prix jsonb;
  v_article jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select localisation, nom into v_localisation, v_nom_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if v_localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez le fournisseur';
  end if;
  if exists (select 1 from public.fournisseurs
    where nom = v_nom_fournisseur and actif is true and id <> p_fournisseur_id) then
    raise exception using errcode = '22023', message = 'Plusieurs fournisseurs portent ce nom ; renommez-les avant de créer un article';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(p_montant, v_localisation, p_taux_attendu);
  v_article := public.creer_article_photo_bon_fournisseur(
    p_fournisseur_id, p_nom, (v_prix ->> 'usd')::numeric,
    p_prix_vente, p_taux_attendu, p_photo
  );
  update public.articles set prix_achat = (v_prix ->> 'fcfa')::integer
  where code = v_article ->> 'code';
  return v_article || jsonb_build_object(
    'prix_achat', (v_prix ->> 'fcfa')::integer,
    'fournisseur_localisation', v_localisation
  );
end
$function$;
revoke all on function public.creer_article_photo_bon_devise(uuid, text, numeric, integer, numeric, text, text)
  from public, anon, authenticated;
grant execute on function public.creer_article_photo_bon_devise(uuid, text, numeric, integer, numeric, text, text)
  to authenticated;

create function public.importer_articles_devise(
  p_articles jsonb, p_fournisseur_id uuid, p_taux_attendu numeric,
  p_localisation_attendue text
)
returns integer language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_item jsonb;
  v_prix jsonb;
  v_lignes jsonb := '[]'::jsonb;
  v_count integer;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select localisation into v_localisation from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if v_localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez le fournisseur';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array'
    or jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023', message = 'Liste d’articles invalide';
  end if;
  for v_item in select value from pg_catalog.jsonb_array_elements(p_articles)
  loop
    if coalesce(v_item ->> 'prix_montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
      raise exception using errcode = '22023', message = 'Prix unitaire invalide';
    end if;
    v_prix := app_private.calculer_prix_fournisseur(
      (v_item ->> 'prix_montant')::numeric, v_localisation, p_taux_attendu
    );
    if (v_prix ->> 'fcfa')::numeric * 3 > 2147483647 then
      raise exception using errcode = '22003', message = 'Prix de vente trop élevé';
    end if;
    v_lignes := v_lignes || jsonb_build_array(v_item || jsonb_build_object(
      'prix_achat', (v_prix ->> 'fcfa')::integer,
      'prix_vente', (v_prix ->> 'fcfa')::integer * 3,
      'prix_achat_usd', null,
      'prix_usd_converti', (v_prix ->> 'usd')::numeric
    ));
  end loop;
  v_count := public.importer_articles(v_lignes, p_fournisseur_id);
  update public.articles a
  set prix_achat_usd = (item.value ->> 'prix_usd_converti')::numeric
  from pg_catalog.jsonb_array_elements(v_lignes) as item(value)
  where a.code = btrim(item.value ->> 'code');
  return v_count;
end
$function$;
revoke all on function public.importer_articles_devise(jsonb, uuid, numeric, text)
  from public, anon, authenticated;
grant execute on function public.importer_articles_devise(jsonb, uuid, numeric, text)
  to authenticated;

create function public.actualiser_prix_articles_coefficient(p_taux numeric, p_coefficient numeric)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_modifies integer;
  v_sans_usd integer;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or p_taux > 1000000000
    or p_taux <> round(p_taux, 6) then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  if p_coefficient is null or p_coefficient <= 0 or p_coefficient > 1000000
    or p_coefficient <> round(p_coefficient, 6) then
    raise exception using errcode = '22023', message = 'Coefficient invalide';
  end if;
  perform 1 from public.articles where actif is true order by id for update;
  if exists (
    select 1 from public.articles a
    left join public.fournisseurs f on f.id = a.fournisseur_id
    where a.actif is true
      and (f.localisation is distinct from 'ETRANGER' or a.prix_achat_usd is not null)
      and (
        (case when f.localisation = 'ETRANGER' then round(a.prix_achat_usd * p_taux)
          else a.prix_achat end) > 2147483647
        or round((case when f.localisation = 'ETRANGER' then round(a.prix_achat_usd * p_taux)
          else a.prix_achat end) * p_coefficient) > 2147483647
        or (f.localisation is distinct from 'ETRANGER'
          and round(a.prix_achat / p_taux, 6) >= 1000000000000)
      )
  ) then
    raise exception using errcode = '22003', message = 'Un prix converti est trop élevé';
  end if;
  update public.articles a
  set prix_achat = (case when f.localisation = 'ETRANGER'
        then round(a.prix_achat_usd * p_taux) else a.prix_achat end)::integer,
      prix_achat_usd = case when f.localisation = 'ETRANGER'
        then a.prix_achat_usd else round(a.prix_achat / p_taux, 6) end,
      prix_vente = round((case when f.localisation = 'ETRANGER'
        then round(a.prix_achat_usd * p_taux) else a.prix_achat end) * p_coefficient)::integer,
      updated_at = now()
  from (select a2.id, f2.localisation from public.articles a2
        left join public.fournisseurs f2 on f2.id = a2.fournisseur_id) f
  where a.id = f.id and a.actif is true
    and (f.localisation is distinct from 'ETRANGER' or a.prix_achat_usd is not null);
  get diagnostics v_modifies = row_count;
  select count(*) into v_sans_usd from public.articles a
  join public.fournisseurs f on f.id = a.fournisseur_id
  where a.actif is true and f.localisation = 'ETRANGER' and a.prix_achat_usd is null;
  perform public.definir_taux_change_usd(p_taux);
  return jsonb_build_object('modifies', v_modifies, 'sans_usd', v_sans_usd);
end
$function$;
revoke all on function public.actualiser_prix_articles_coefficient(numeric, numeric)
  from public, anon, authenticated;
grant execute on function public.actualiser_prix_articles_coefficient(numeric, numeric)
  to authenticated;