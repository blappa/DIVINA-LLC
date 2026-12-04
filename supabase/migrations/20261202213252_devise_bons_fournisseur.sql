alter table public.fournisseurs add column localisation text
  check (localisation in ('CAMEROUN', 'ETRANGER'));

alter table public.commandes_fournisseurs
  add column devise text not null default 'FCFA' check (devise in ('FCFA', 'USD')),
  add column taux_usd numeric(16, 6),
  add column total_devise numeric(30, 6);
alter table public.commandes_fournisseurs_lignes
  add column prix_devise numeric(30, 6);

create table app_private.taux_change_usd (
  id boolean primary key default true check (id),
  taux numeric(16, 6) not null check (taux > 0 and taux <= 1000000000)
);
revoke all on app_private.taux_change_usd from public, anon, authenticated;

create function public.get_taux_change_usd()
returns numeric language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return (select taux from app_private.taux_change_usd where id);
end
$function$;
revoke all on function public.get_taux_change_usd() from public, anon, authenticated;
grant execute on function public.get_taux_change_usd() to authenticated;

create function public.definir_taux_change_usd(p_taux numeric)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or p_taux > 1000000000
    or p_taux <> round(p_taux, 6) then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  insert into app_private.taux_change_usd(id, taux) values (true, p_taux)
  on conflict (id) do update set taux = excluded.taux;
end
$function$;
revoke all on function public.definir_taux_change_usd(numeric) from public, anon, authenticated;
grant execute on function public.definir_taux_change_usd(numeric) to authenticated;

alter function public.importer_articles_usd(jsonb, uuid, numeric) set schema app_private;
revoke all on function app_private.importer_articles_usd(jsonb, uuid, numeric) from public, anon, authenticated;
create function public.importer_articles_usd(p_articles jsonb, p_fournisseur_id uuid, p_taux numeric)
returns integer language plpgsql security definer set search_path = ''
as $function$
declare v_result integer;
begin
  v_result := app_private.importer_articles_usd(p_articles, p_fournisseur_id, p_taux);
  perform public.definir_taux_change_usd(p_taux);
  return v_result;
end
$function$;
revoke all on function public.importer_articles_usd(jsonb, uuid, numeric) from public, anon, authenticated;
grant execute on function public.importer_articles_usd(jsonb, uuid, numeric) to authenticated;

alter function public.actualiser_prix_articles_usd(numeric) set schema app_private;
revoke all on function app_private.actualiser_prix_articles_usd(numeric) from public, anon, authenticated;
create function public.actualiser_prix_articles_usd(p_taux numeric)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_result jsonb;
begin
  v_result := app_private.actualiser_prix_articles_usd(p_taux);
  perform public.definir_taux_change_usd(p_taux);
  return v_result;
end
$function$;
revoke all on function public.actualiser_prix_articles_usd(numeric) from public, anon, authenticated;
grant execute on function public.actualiser_prix_articles_usd(numeric) to authenticated;

alter function public.creer_commande_fournisseur(uuid, date, jsonb) set schema app_private;
revoke all on function app_private.creer_commande_fournisseur(uuid, date, jsonb) from public, anon, authenticated;
create function public.creer_commande_fournisseur(p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  raise exception using errcode = '55000',
    message = 'Mettez l’application à jour pour créer un bon dans la bonne devise';
end
$function$;
revoke all on function public.creer_commande_fournisseur(uuid, date, jsonb) from public, anon, authenticated;
grant execute on function public.creer_commande_fournisseur(uuid, date, jsonb) to authenticated;

create function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb, p_taux_attendu numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_taux numeric;
  v_devise text;
  v_lignes jsonb;
  v_result jsonb;
  v_total numeric;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select localisation into v_localisation from public.fournisseurs
  where id = p_fournisseur_id and actif is true for share;
  if v_localisation is null then
    raise exception using errcode = '22023', message = 'Renseignez la localisation du fournisseur';
  end if;
  v_devise := case when v_localisation = 'CAMEROUN' then 'FCFA' else 'USD' end;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir un article';
  end if;
  perform 1 from public.articles as a
    join jsonb_to_recordset(p_lignes) as l(code text) on a.code = btrim(l.code)
    order by a.id for share of a;
  if v_devise = 'FCFA' then
    select taux into v_taux from app_private.taux_change_usd where id for share;
    if v_taux is null then
      raise exception using errcode = '22023', message = 'Renseignez le taux global USD/FCFA';
    end if;
    if v_taux is distinct from p_taux_attendu then
      raise exception using errcode = '55000', message = 'Le taux a changé. Actualisez le bon avant de continuer';
    end if;
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
    left join public.articles as a on a.code = btrim(l.code) and a.actif is true
    where a.id is null or a.prix_achat_usd is null or l.prix_usd is distinct from a.prix_achat_usd
      or l.quantite is null or l.quantite <= 0
  ) then
    raise exception using errcode = '22023',
      message = 'Article introuvable, sans prix USD ou prix modifié. Actualisez les articles';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
    where v_devise = 'FCFA' and round(l.prix_usd * v_taux) > 2147483647
  ) then
    raise exception using errcode = '22003', message = 'Prix converti trop élevé';
  end if;
  select jsonb_agg(jsonb_build_object(
      'code', a.code, 'quantite', l.quantite,
      'prix_achat', case when v_devise = 'FCFA'
        then round(l.prix_usd * v_taux)::integer else a.prix_achat end
    )),
    sum(l.quantite * case when v_devise = 'FCFA'
      then round(l.prix_usd * v_taux) else l.prix_usd end)
  into v_lignes, v_total
  from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
  join public.articles as a on a.code = btrim(l.code);
  v_result := app_private.creer_commande_fournisseur(p_fournisseur_id, p_date_prevue, v_lignes);
  update public.commandes_fournisseurs set devise = v_devise, taux_usd = v_taux, total_devise = v_total
  where id = (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs_lignes as cl
  set prix_devise = case when v_devise = 'FCFA'
    then round(l.prix_usd * v_taux) else l.prix_usd end
  from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
  where cl.commande_id = (v_result ->> 'id')::uuid and cl.code = btrim(l.code);
  return v_result || jsonb_build_object('devise', v_devise, 'total_devise', v_total, 'taux_usd', v_taux);
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric) from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric) to authenticated;

create function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise, 'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end)
  from public.get_commandes_fournisseurs() as b
  join public.commandes_fournisseurs as c on c.id = b.id
  order by c.created_at desc
$function$;
revoke all on function public.get_bons_fournisseurs_devise() from public, anon, authenticated;
grant execute on function public.get_bons_fournisseurs_devise() to authenticated;

create function public.get_lignes_bon_fournisseur_devise(p_commande_id uuid)
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object('prix_devise',
    case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(l.prix_devise, l.prix_achat) end)
  from public.get_lignes_commande_fournisseur(p_commande_id) as b
  join public.commandes_fournisseurs_lignes as l on l.id = b.id
  order by l.produit
$function$;
revoke all on function public.get_lignes_bon_fournisseur_devise(uuid) from public, anon, authenticated;
grant execute on function public.get_lignes_bon_fournisseur_devise(uuid) to authenticated;