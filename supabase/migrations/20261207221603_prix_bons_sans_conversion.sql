create or replace function public.creer_bon_fournisseur_devise(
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
  v_nouveau_format boolean;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir un article';
  end if;
  select exists (
    select 1 from jsonb_array_elements(p_lignes) as i(value)
    where i.value ? 'prix_devise'
  ) into v_nouveau_format;
  select localisation into v_localisation from public.fournisseurs
  where id = p_fournisseur_id and actif is true for share;
  if not found then
    raise exception using errcode = '22023', message = 'Fournisseur introuvable';
  end if;
  if v_nouveau_format and (v_localisation is null
      or v_localisation not in ('CAMEROUN', 'ETRANGER')) then
    raise exception using errcode = '22023', message = 'Localisation du fournisseur manquante';
  end if;
  v_localisation := coalesce(v_localisation, 'ETRANGER');
  v_devise := case when v_localisation = 'CAMEROUN' then 'FCFA' else 'USD' end;
  perform 1 from public.articles as a
    join jsonb_to_recordset(p_lignes) as l(code text) on a.code = btrim(l.code)
    order by a.id for share of a;

  if v_nouveau_format then
    if exists (
      select 1 from jsonb_array_elements(p_lignes) as i(value)
      where coalesce(i.value ->> 'quantite', '') !~ '^[0-9]+$'
        or coalesce(i.value ->> 'prix_devise', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
    ) then
      raise exception using errcode = '22023', message = 'Quantité ou prix invalide';
    end if;
    if exists (
      select 1 from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_devise numeric)
      left join public.articles as a on a.code = btrim(l.code) and a.actif is true
      where a.id is null or a.fournisseur_id is distinct from p_fournisseur_id
        or l.quantite <= 0
        or (v_devise = 'FCFA' and l.prix_devise is distinct from a.prix_achat::numeric)
        or (v_devise = 'USD' and l.prix_devise is distinct from a.prix_achat_usd)
    ) then
      raise exception using errcode = '22023',
        message = 'Article non associé au fournisseur, sans prix ou prix modifié. Actualisez les articles.';
    end if;
    select jsonb_agg(jsonb_build_object(
        'code', a.code, 'quantite', l.quantite, 'prix_achat', a.prix_achat
      )), sum(l.quantite * l.prix_devise)
    into v_lignes, v_total
    from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_devise numeric)
    join public.articles as a on a.code = btrim(l.code);
    v_result := app_private.creer_commande_fournisseur(p_fournisseur_id, p_date_prevue, v_lignes);
    update public.commandes_fournisseurs
    set devise = v_devise, taux_usd = null, total_devise = v_total
    where id = (v_result ->> 'id')::uuid;
    update public.commandes_fournisseurs_lignes as cl
    set prix_devise = l.prix_devise
    from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_devise numeric)
    where cl.commande_id = (v_result ->> 'id')::uuid and cl.code = btrim(l.code);
    return v_result || jsonb_build_object('devise', v_devise, 'total_devise', v_total, 'taux_usd', null);
  end if;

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
    where a.id is null or a.fournisseur_id is distinct from p_fournisseur_id
      or a.prix_achat_usd is null or l.prix_usd is distinct from a.prix_achat_usd
      or l.quantite is null or l.quantite <= 0
  ) then
    raise exception using errcode = '22023',
      message = 'Article non associé au fournisseur, sans prix USD ou prix modifié. Actualisez les articles';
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