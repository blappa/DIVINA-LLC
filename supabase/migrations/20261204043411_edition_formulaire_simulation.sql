create function public.get_simulation_edition(p_simulation_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select jsonb_build_object(
    'simulation', to_jsonb(s),
    'version', s.xmin::text,
    'frequence', coalesce(s.criteres_selection ->> 'frequence', o.frequence_notification),
    'suivre', coalesce((s.criteres_selection ->> 'suivre')::boolean, o.suivre),
    'bon_id', b.id,
    'bon_version', b.updated_at,
    'bon_fournisseur_id', b.fournisseur_id,
    'bon_payee', b.payee,
    'bon_verrouillage_anticipe', b.verrouillage_anticipe,
    'stocks_recus', coalesce((
      select jsonb_object_agg(l.code, sl.stock)
      from public.commandes_fournisseurs_lignes l
      join public.simulations_objectif_lignes sl
        on sl.simulation_id = s.id and sl.code = l.code
      where l.commande_id = b.id and l.qte_recue > 0
    ), '{}'::jsonb)
  ) into v_result
  from public.simulations_objectif s
  left join public.objectifs_ca o on o.id = s.objectif_id
  left join public.commandes_fournisseurs b on b.simulation_id = s.id and b.statut <> 'ANNULEE'
  where s.id = p_simulation_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  return v_result;
end
$function$;
revoke all on function public.get_simulation_edition(uuid) from public, anon, authenticated;
grant execute on function public.get_simulation_edition(uuid) to authenticated;

create function public.modifier_formulaire_simulation(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_bon public.commandes_fournisseurs%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_article public.articles%rowtype;
  v_item jsonb;
  v_code text;
  v_part integer;
  v_quantite integer;
  v_stock integer;
  v_commander integer;
  v_total_parts bigint := 0;
  v_lignes_bon jsonb := '[]'::jsonb;
  v_fournisseur_id uuid;
  v_devise text;
  v_min numeric;
  v_max numeric;
  v_nombre integer;
  v_objectif_id uuid;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0 or p_debut is null
    or p_fin is null or p_fin < p_debut
    or p_frequence not in ('QUOTIDIENNE', 'HEBDOMADAIRE') or p_frequence is null
    or p_suivre is null or jsonb_typeof(p_criteres) is distinct from 'object'
    or jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Formulaire de simulation invalide';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by nullif(btrim(i.value ->> 'code'), '')
    having nullif(btrim(i.value ->> 'code'), '') is null or count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Code-barres invalide ou dupliqué';
  end if;
  if (p_criteres ->> 'prix_min' is not null and p_criteres ->> 'prix_min' !~ '^[0-9]+(\.[0-9]{1,6})?$')
    or (p_criteres ->> 'prix_max' is not null and p_criteres ->> 'prix_max' !~ '^[0-9]+(\.[0-9]{1,6})?$')
    or (p_criteres ->> 'nombre' is not null and p_criteres ->> 'nombre' !~ '^[0-9]+$') then
    raise exception using errcode = '22023', message = 'Filtres de simulation invalides';
  end if;
  v_fournisseur_id := nullif(p_criteres ->> 'fournisseur_id', '')::uuid;
  v_min := (p_criteres ->> 'prix_min')::numeric;
  v_max := (p_criteres ->> 'prix_max')::numeric;
  v_nombre := (p_criteres ->> 'nombre')::integer;
  if (v_min is not null and v_max is not null and v_min > v_max)
    or (v_nombre is not null and (v_nombre <= 0 or v_nombre <> jsonb_array_length(p_lignes)))
    or (v_fournisseur_id is null and (v_min is not null or v_max is not null)) then
    raise exception using errcode = '22023', message = 'Filtres de simulation invalides';
  end if;
  if v_fournisseur_id is not null then
    select * into v_fournisseur from public.fournisseurs
    where id = v_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = '22023', message = 'Fournisseur indisponible';
    end if;
    v_devise := case v_fournisseur.localisation when 'CAMEROUN' then 'FCFA'
      when 'ETRANGER' then 'USD' end;
    if (v_min is not null or v_max is not null)
      and (v_devise is null or p_criteres ->> 'devise' is distinct from v_devise) then
      raise exception using errcode = '22023', message = 'Devise du fournisseur indisponible ou modifiée';
    end if;
    if v_devise = 'FCFA' and (v_min <> trunc(v_min) or v_max <> trunc(v_max)) then
      raise exception using errcode = '22023', message = 'Les prix FCFA doivent être entiers';
    end if;
  end if;

  if p_bon_id is not null then
    select * into v_bon from public.commandes_fournisseurs
    where id = p_bon_id for update;
    if not found or v_bon.simulation_id is distinct from p_simulation_id
      or v_bon.statut = 'ANNULEE' or v_bon.updated_at is distinct from p_bon_version then
      raise exception using errcode = '55000', message = 'Le bon a changé. Actualisez la simulation';
    end if;
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_simulation_id and xmin::text = p_version for update;
  if not found then
    raise exception using errcode = '55000', message = 'La simulation a changé. Actualisez-la';
  end if;
  if v_simulation.annulee_le is not null
    or v_simulation.bon_commande_cree is distinct from (p_bon_id is not null)
    or (p_bon_id is not null and (v_bon.payee or v_bon.verrouillage_anticipe))
    or (p_bon_id is null and exists (select 1 from public.commandes_fournisseurs
      where simulation_id = p_simulation_id and statut <> 'ANNULEE')) then
    raise exception using errcode = '55000', message = 'Simulation verrouillée ou bon associé modifié';
  end if;
  if p_bon_id is not null then
    v_fournisseur_id := coalesce(v_fournisseur_id, v_bon.fournisseur_id);
    if v_fournisseur_id is distinct from v_bon.fournisseur_id
      and (v_bon.statut = 'RECUE' or exists (select 1 from public.commandes_fournisseurs_lignes
        where commande_id = p_bon_id and qte_recue > 0)) then
      raise exception using errcode = '22023',
        message = 'Impossible de changer de fournisseur après une réception';
    end if;
    select * into v_fournisseur from public.fournisseurs
    where id = v_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = '22023', message = 'Fournisseur du bon indisponible';
    end if;
    v_devise := case when v_fournisseur.localisation = 'CAMEROUN' then 'FCFA' else 'USD' end;
  end if;

  perform 1 from public.articles a
  join jsonb_array_elements(p_lignes) i(value) on a.code = btrim(i.value ->> 'code')
  order by a.id for share of a;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_item ->> 'code');
    if coalesce(v_item ->> 'part_cible', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'stock', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'a_commander', '') !~ '^[0-9]+$' then
      raise exception using errcode = '22023', message = 'Ligne de simulation invalide';
    end if;
    select * into v_article from public.articles where code = v_code and actif is true;
    if not found or v_article.prix_vente <= 0
      or ((p_criteres ->> 'fournisseur_id') is not null
        and v_article.fournisseur_id::text is distinct from p_criteres ->> 'fournisseur_id')
      or (v_min is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end is null)
      or (v_max is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end is null)
      or (v_min is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end < v_min)
      or (v_max is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end > v_max)
      or (v_item ->> 'prix_achat')::integer is distinct from v_article.prix_achat
      or (v_item ->> 'prix_vente')::integer is distinct from v_article.prix_vente
      or (v_item ->> 'prix_achat_usd_snapshot')::numeric is distinct from v_article.prix_achat_usd then
      raise exception using errcode = '55000',
        message = 'Article, prix ou fournisseur modifié ; actualisez le catalogue';
    end if;
    select coalesce((
      select sl.stock from public.commandes_fournisseurs_lignes bl
      join public.simulations_objectif_lignes sl on sl.simulation_id = p_simulation_id and sl.code = bl.code
      where bl.commande_id = p_bon_id and bl.code = v_code and bl.qte_recue > 0
    ), v_article.quantite) into v_stock;
    if (v_item ->> 'stock')::integer is distinct from v_stock then
      raise exception using errcode = '55000', message = 'Stock modifié ; actualisez la simulation';
    end if;
    v_part := (v_item ->> 'part_cible')::integer;
    v_total_parts := v_total_parts + v_part;
    v_quantite := ceil(v_part::numeric / v_article.prix_vente)::integer;
    v_commander := greatest(0, v_quantite - v_stock);
    if (v_item ->> 'a_commander')::integer is distinct from v_commander then
      raise exception using errcode = '22023', message = 'Quantité à commander invalide';
    end if;
    if p_bon_id is not null and v_article.fournisseur_id = v_fournisseur_id
      and v_commander > 0 then
      if v_devise = 'USD' and v_article.prix_achat_usd is null then
        raise exception using errcode = '22023', message = 'Prix USD manquant pour le bon';
      end if;
      v_lignes_bon := v_lignes_bon || jsonb_build_array(jsonb_build_object(
        'code', v_code, 'quantite', v_commander,
        'prix_devise', case when v_devise = 'USD' then v_article.prix_achat_usd
          else v_article.prix_achat::numeric end
      ));
    end if;
  end loop;
  if v_total_parts <> p_montant_cible then
    raise exception using errcode = '22023', message = 'Les parts ne correspondent pas à l’objectif';
  end if;
  if p_bon_id is not null and jsonb_array_length(v_lignes_bon) = 0 then
    raise exception using errcode = '22023',
      message = 'Le bon doit conserver au moins un article à commander pour son fournisseur';
  end if;

  delete from public.simulations_objectif_lignes where simulation_id = p_simulation_id;
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
    fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot,
    prix_achat_usd_snapshot, taux_usd_snapshot
  )
  select p_simulation_id, a.id, a.code, a.nom, a.image_url, a.prix_achat, a.prix_vente,
    (i.value ->> 'stock')::integer, (i.value ->> 'part_cible')::integer,
    ceil((i.value ->> 'part_cible')::numeric / a.prix_vente)::integer,
    ceil((i.value ->> 'part_cible')::numeric / a.prix_vente) * 7 / (p_fin - p_debut + 1),
    (i.value ->> 'a_commander')::integer,
    a.prix_achat::bigint * ceil((i.value ->> 'part_cible')::numeric / a.prix_vente)::bigint,
    a.prix_vente::bigint * ceil((i.value ->> 'part_cible')::numeric / a.prix_vente)::bigint,
    a.fournisseur_id, f.nom,
    case f.localisation when 'CAMEROUN' then 'FCFA' when 'ETRANGER' then 'USD' end,
    a.prix_achat_usd, nullif(i.value ->> 'taux_usd_snapshot', '')::numeric
  from jsonb_array_elements(p_lignes) i(value)
  join public.articles a on a.code = btrim(i.value ->> 'code')
  left join public.fournisseurs f on f.id = a.fournisseur_id;
  update public.simulations_objectif s set
    montant_cible = p_montant_cible, debut = p_debut, fin = p_fin, fin_initiale = p_fin,
    criteres_selection = p_criteres || jsonb_build_object('frequence', p_frequence, 'suivre', p_suivre),
    cout_achat_total = t.cout, revenu_prevu_total = t.revenu, quantite_totale = t.quantite
  from (select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
    sum(quantite)::integer as quantite from public.simulations_objectif_lignes
    where simulation_id = p_simulation_id) t where s.id = p_simulation_id;
  v_objectif_id := v_simulation.objectif_id;
  if v_objectif_id is null then
    insert into public.objectifs_ca(
      cree_par, montant_cible, debut, fin, frequence_notification, suivre
    ) values (
      public.current_employe_id(), p_montant_cible, p_debut, p_fin, p_frequence, p_suivre
    ) returning id into v_objectif_id;
    update public.simulations_objectif set objectif_id = v_objectif_id
    where id = p_simulation_id;
  else
    update public.objectifs_ca set montant_cible = p_montant_cible, debut = p_debut,
      fin = p_fin, frequence_notification = p_frequence, suivre = p_suivre
    where id = v_objectif_id;
  end if;

  if p_bon_id is not null then
    if v_fournisseur_id is distinct from v_bon.fournisseur_id then
      delete from public.commandes_fournisseurs_lignes where commande_id = p_bon_id;
    end if;
    update public.commandes_fournisseurs set fournisseur_id = v_fournisseur_id, devise = v_devise,
      taux_usd = case when v_fournisseur_id is distinct from v_bon.fournisseur_id
        then null else taux_usd end
    where id = p_bon_id;
    select updated_at into p_bon_version from public.commandes_fournisseurs where id = p_bon_id;
    perform public.modifier_bon_fournisseur(p_bon_id, p_bon_version, v_lignes_bon);
  end if;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;
revoke all on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) to authenticated;