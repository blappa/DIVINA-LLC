create function app_private.verrouiller_administrateur_prix()
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform 1 from public.employes e
  where e.auth_user_id = auth.uid()
    and e.role = 'ADMINISTRATEUR' and e.actif is true
  for share;
  if not found then
    raise exception using errcode = '42501',
      message = 'Prix et taux globaux réservés à l’administrateur actif';
  end if;
end
$function$;
revoke all on function app_private.verrouiller_administrateur_prix()
  from public, anon, authenticated;

create or replace function public.get_taux_change_usd()
returns numeric language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
  ) then
    raise exception using errcode = '42501', message = 'Accès au taux non autorisé';
  end if;
  return (select taux from app_private.taux_change_usd where id);
end
$function$;

create or replace function public.get_coefficient_vente()
returns numeric language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
  ) then
    raise exception using errcode = '42501', message = 'Accès au coefficient non autorisé';
  end if;
  return coalesce(
    (select coefficient from app_private.taux_change_usd where id), 1
  );
end
$function$;

create or replace function public.definir_taux_change_usd(p_taux numeric)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.verrouiller_administrateur_prix();
  if p_taux is null or p_taux <= 0 or p_taux > 1000000000
    or p_taux <> round(p_taux, 6) then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  insert into app_private.taux_change_usd(id, taux) values (true, p_taux)
  on conflict (id) do update set taux = excluded.taux;
end
$function$;

create or replace function public.definir_coefficient_vente(p_coefficient numeric)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.verrouiller_administrateur_prix();
  if p_coefficient is null or p_coefficient <= 0 or p_coefficient > 1000000
    or p_coefficient <> round(p_coefficient, 6) then
    raise exception using errcode = '22023', message = 'Coefficient invalide';
  end if;
  update app_private.taux_change_usd set coefficient = p_coefficient where id;
  if not found then
    raise exception using errcode = '55000',
      message = 'Configurez d’abord le taux de change global';
  end if;
end
$function$;

create or replace function public.importer_articles_usd(
  p_articles jsonb, p_fournisseur_id uuid, p_taux numeric
)
returns integer language plpgsql security definer set search_path = ''
as $function$
declare
  v_result integer;
  v_taux numeric;
begin
  v_result := app_private.importer_articles_usd(p_articles, p_fournisseur_id, p_taux);
  select taux into v_taux from app_private.taux_change_usd where id for share;
  if v_taux is null or v_taux is distinct from p_taux then
    raise exception using errcode = '55000',
      message = 'Le taux global est absent ou a changé. Actualisez le taux.';
  end if;
  return v_result;
end
$function$;

create or replace function public.actualiser_prix_articles_usd(
  p_taux numeric, p_coefficient numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_modifies integer;
  v_sans_usd integer;
begin
  perform app_private.verrouiller_administrateur_prix();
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
    select 1 from public.articles
    where actif is true and prix_achat_usd is not null
      and (round(prix_achat_usd * p_taux) > 2147483647
        or round(round(prix_achat_usd * p_taux) * p_coefficient) > 2147483647)
  ) then
    raise exception using errcode = '22003', message = 'Un prix converti est trop élevé';
  end if;
  update public.articles
  set prix_achat = round(prix_achat_usd * p_taux)::integer,
      prix_vente = round(round(prix_achat_usd * p_taux) * p_coefficient)::integer,
      updated_at = now()
  where actif is true and prix_achat_usd is not null;
  get diagnostics v_modifies = row_count;
  select count(*) into v_sans_usd from public.articles
  where actif is true and prix_achat_usd is null;
  perform public.definir_taux_change_usd(p_taux);
  return jsonb_build_object('modifies', v_modifies, 'sans_usd', v_sans_usd);
end
$function$;

create or replace function public.actualiser_prix_articles_usd(p_taux numeric)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  return public.actualiser_prix_articles_usd(p_taux, 3);
end
$function$;

create or replace function public.actualiser_prix_articles_coefficient(
  p_taux numeric, p_coefficient numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_modifies integer;
  v_sans_usd integer;
begin
  perform app_private.verrouiller_administrateur_prix();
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
  insert into app_private.taux_change_usd(id, taux, coefficient)
  values (true, p_taux, p_coefficient)
  on conflict (id) do update
    set taux = excluded.taux, coefficient = excluded.coefficient;
  return jsonb_build_object('modifies', v_modifies, 'sans_usd', v_sans_usd);
end
$function$;

revoke all on function public.get_taux_change_usd() from public, anon, authenticated;
revoke all on function public.get_coefficient_vente() from public, anon, authenticated;
revoke all on function public.definir_taux_change_usd(numeric) from public, anon, authenticated;
revoke all on function public.definir_coefficient_vente(numeric) from public, anon, authenticated;
revoke all on function public.importer_articles_usd(jsonb, uuid, numeric)
  from public, anon, authenticated;
revoke all on function public.actualiser_prix_articles_usd(numeric)
  from public, anon, authenticated;
revoke all on function public.actualiser_prix_articles_usd(numeric, numeric)
  from public, anon, authenticated;
revoke all on function public.actualiser_prix_articles_coefficient(numeric, numeric)
  from public, anon, authenticated;
grant execute on function public.get_taux_change_usd() to authenticated;
grant execute on function public.get_coefficient_vente() to authenticated;
grant execute on function public.definir_taux_change_usd(numeric) to authenticated;
grant execute on function public.definir_coefficient_vente(numeric) to authenticated;
grant execute on function public.importer_articles_usd(jsonb, uuid, numeric) to authenticated;
grant execute on function public.actualiser_prix_articles_usd(numeric) to authenticated;
grant execute on function public.actualiser_prix_articles_usd(numeric, numeric) to authenticated;
grant execute on function public.actualiser_prix_articles_coefficient(numeric, numeric)
  to authenticated;

create or replace function public.get_articles_localisation()
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, prix_achat_usd numeric, image_url text,
  fournisseur_localisation text, fournisseur_nom text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    case when public.current_employe_role() in ('PROPRIETAIRE', 'ADMINISTRATEUR')
      then a.prix_achat end,
    case when public.current_employe_role() in ('PROPRIETAIRE', 'ADMINISTRATEUR')
      then a.prix_achat_usd end,
    a.image_url,
    case
      when f.id is null then null
      when f.localisation = 'CAMEROUN' then 'CAMEROUN'
      else 'ETRANGER'
    end::text,
    f.nom, a.created_at
  from public.articles a
  left join public.fournisseurs f on a.fournisseur_id = f.id
  where auth.uid() is not null
    and public.current_employe_role() is not null
    and a.actif is true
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
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    or (p_archives and v_role not in ('PROPRIETAIRE', 'ADMINISTRATEUR')) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
      case when v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR') then a.prix_achat end,
      case when v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR') then a.prix_achat_usd end,
      a.image_url, f.id, f.nom, f.localisation, a.created_at,
      (select count(*) from public.photos_articles p where p.article_id = a.id)
    from public.articles a
    left join public.fournisseurs f on f.id = a.fournisseur_id
    where a.actif = not p_archives and not a.supprime_definitivement
    order by a.code;
end
$function$;