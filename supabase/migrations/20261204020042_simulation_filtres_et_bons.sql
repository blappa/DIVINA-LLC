alter table public.simulations_objectif
  add column criteres_selection jsonb
    check (criteres_selection is null or jsonb_typeof(criteres_selection) = 'object');

alter table public.commandes_fournisseurs
  add column payee boolean not null default false,
  add column verrouillage_anticipe boolean not null default false;

create function public.enregistrer_simulation_avec_criteres(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb, p_criteres jsonb
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_id uuid;
begin
  if jsonb_typeof(p_criteres) is distinct from 'object' then
    raise exception using errcode = '22023', message = 'Critères de sélection invalides';
  end if;
  v_id := public.enregistrer_simulation_objectif(
    p_objectif_id, p_montant_cible, p_debut, p_fin,
    p_cout_achat_total, p_revenu_prevu_total, p_quantite_totale, p_lignes
  );
  update public.simulations_objectif set criteres_selection = p_criteres where id = v_id;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_simulation_avec_criteres(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_avec_criteres(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb
) to authenticated;

create function public.remplacer_lignes_simulation_objectif(
  p_simulation_id uuid, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_item jsonb;
  v_code text;
  v_part integer;
  v_achat integer;
  v_vente integer;
  v_stock integer;
  v_quantite integer;
  v_commander integer;
  v_total_parts bigint := 0;
  v_article_id uuid;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array'
    or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'La simulation doit contenir au moins un article';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) as i(value)
    group by nullif(btrim(i.value ->> 'code'), '')
    having nullif(btrim(i.value ->> 'code'), '') is null or count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Code-barres invalide ou dupliqué';
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_simulation.bon_commande_cree then
    raise exception using errcode = '55000',
      message = 'Modifiez le bon associé plutôt que la simulation';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) as i(value)
    where not exists (
      select 1 from public.simulations_objectif_lignes as l
      where l.simulation_id = p_simulation_id and l.code = btrim(i.value ->> 'code')
    )
    and not exists (
      select 1 from public.articles as a
      where a.code = btrim(i.value ->> 'code') and a.actif is true
        and exists (
          select 1 from public.simulations_objectif_lignes as ancien
          where ancien.simulation_id = p_simulation_id
            and ancien.fournisseur_id_snapshot is not distinct from a.fournisseur_id
            and not exists (select 1 from jsonb_array_elements(p_lignes) as nouveau(value)
              where btrim(nouveau.value ->> 'code') = ancien.code)
        )
        and (v_simulation.criteres_selection ->> 'fournisseur_id' is null
          or a.fournisseur_id::text = v_simulation.criteres_selection ->> 'fournisseur_id')
        and (v_simulation.criteres_selection ->> 'prix_min' is null
          or case v_simulation.criteres_selection ->> 'devise'
            when 'USD' then a.prix_achat_usd
            when 'FCFA' then a.prix_achat::numeric
            else null end >= (v_simulation.criteres_selection ->> 'prix_min')::numeric)
        and (v_simulation.criteres_selection ->> 'prix_max' is null
          or case v_simulation.criteres_selection ->> 'devise'
            when 'USD' then a.prix_achat_usd
            when 'FCFA' then a.prix_achat::numeric
            else null end <= (v_simulation.criteres_selection ->> 'prix_max')::numeric)
    )
  ) then
    raise exception using errcode = '22023',
      message = 'Article de remplacement indisponible ou hors fournisseur et filtres du rapport';
  end if;
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    if coalesce(v_item ->> 'part_cible', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'stock', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'a_commander', '') !~ '^[0-9]+$'
      or nullif(btrim(v_item ->> 'produit'), '') is null then
      raise exception using errcode = '22023', message = 'Ligne de simulation invalide';
    end if;
    v_total_parts := v_total_parts + (v_item ->> 'part_cible')::integer;
  end loop;
  if v_total_parts <> v_simulation.montant_cible then
    raise exception using errcode = '22023', message = 'Les parts ne correspondent pas à l’objectif';
  end if;
  delete from public.simulations_objectif_lignes as l
  where l.simulation_id = p_simulation_id
    and not exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
      where btrim(i.value ->> 'code') = l.code);
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_item ->> 'code');
    v_part := (v_item ->> 'part_cible')::integer;
    v_achat := (v_item ->> 'prix_achat')::integer;
    v_vente := (v_item ->> 'prix_vente')::integer;
    v_stock := (v_item ->> 'stock')::integer;
    v_commander := (v_item ->> 'a_commander')::integer;
    if v_vente <= 0 then
      raise exception using errcode = '22023', message = 'Prix de vente invalide';
    end if;
    v_quantite := ceil(v_part::numeric / v_vente)::integer;
    select a.id into v_article_id from public.articles as a where a.code = v_code;
    insert into public.simulations_objectif_lignes (
      simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente,
      stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
      fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot,
      prix_achat_usd_snapshot, taux_usd_snapshot
    ) values (
      p_simulation_id, v_article_id, v_code, v_item ->> 'produit', v_item ->> 'image_url',
      v_achat, v_vente, v_stock, v_part, v_quantite,
      v_quantite::numeric * 7 / (v_simulation.fin - v_simulation.debut + 1),
      v_commander, v_achat::bigint * v_quantite, v_vente::bigint * v_quantite,
      nullif(v_item ->> 'fournisseur_id_snapshot', '')::uuid,
      v_item ->> 'fournisseur_nom_snapshot', v_item ->> 'devise_achat_snapshot',
      nullif(v_item ->> 'prix_achat_usd_snapshot', '')::numeric,
      nullif(v_item ->> 'taux_usd_snapshot', '')::numeric
    ) on conflict (simulation_id, code) do update set
      prix_achat = excluded.prix_achat, prix_vente = excluded.prix_vente,
      part_cible = excluded.part_cible, quantite = excluded.quantite,
      par_semaine = excluded.par_semaine, a_commander = excluded.a_commander,
      cout_total = excluded.cout_total, revenu_prevu = excluded.revenu_prevu,
      prix_achat_usd_snapshot = excluded.prix_achat_usd_snapshot;
  end loop;
  update public.simulations_objectif as s
  set cout_achat_total = t.cout, revenu_prevu_total = t.revenu,
      quantite_totale = t.quantite
  from (
    select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
      sum(quantite)::integer as quantite
    from public.simulations_objectif_lignes where simulation_id = p_simulation_id
  ) as t where s.id = p_simulation_id;
end
$function$;
revoke all on function public.remplacer_lignes_simulation_objectif(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.remplacer_lignes_simulation_objectif(uuid, jsonb)
  to authenticated;

create function app_private.decaler_simulation_bon(p_simulation_id uuid, p_nouveau_debut date)
returns void language plpgsql set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_fin date;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_nouveau_debut is null
    or p_nouveau_debut < (now() at time zone 'Africa/Douala')::date then
    raise exception using errcode = '22023', message = 'Choisissez une date de début valide';
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_simulation_id for update;
  if not found or v_simulation.annulee_le is not null then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable ou annulée';
  end if;
  v_fin := p_nouveau_debut + (v_simulation.fin - v_simulation.debut);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif
  set debut = p_nouveau_debut, fin = v_fin,
      fin_initiale = p_nouveau_debut + (v_simulation.fin_initiale - v_simulation.debut)
  where id = p_simulation_id;
  update public.simulations_objectif_lignes
  set par_semaine = quantite::numeric * 7 / (v_fin - p_nouveau_debut + 1)
  where simulation_id = p_simulation_id;
  update public.objectifs_ca set debut = p_nouveau_debut, fin = v_fin
  where id = v_simulation.objectif_id;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;
revoke all on function app_private.decaler_simulation_bon(uuid, date)
  from public, anon, authenticated;

create function public.creer_bon_simulation_petite_quantite(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid, p_nouveau_debut date
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_nombre bigint;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or p_nouveau_debut is null
    or p_nouveau_debut < (now() at time zone 'Africa/Douala')::date then
    raise exception using errcode = '22023', message = 'Choisissez une date de début valide';
  end if;
  select sum(l.quantite) into v_nombre
  from jsonb_to_recordset(p_lignes) as l(quantite integer);
  if v_nombre is null or v_nombre <= 0 or v_nombre >= 100 then
    raise exception using errcode = '22023',
      message = 'Cette option est réservée aux bons de moins de 100 unités';
  end if;
  v_resultat := public.creer_bon_fournisseur_simulation(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu, p_simulation_id
  );
  update public.commandes_fournisseurs set verrouillage_anticipe = true
  where id = (v_resultat ->> 'id')::uuid;
  perform app_private.decaler_simulation_bon(p_simulation_id, p_nouveau_debut);
  return v_resultat;
end
$function$;
revoke all on function public.creer_bon_simulation_petite_quantite(
  uuid, date, jsonb, numeric, uuid, date
) from public, anon, authenticated;
grant execute on function public.creer_bon_simulation_petite_quantite(
  uuid, date, jsonb, numeric, uuid, date
) to authenticated;

create or replace function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise,
    'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end,
    'payee', case when public.current_employe_role() = 'PROPRIETAIRE' then c.payee end,
    'updated_at', c.updated_at,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE' then c.simulation_id end,
    'simulation_numero', s.numero,
    'issue_de_simulation', c.simulation_id is not null)
  from public.get_commandes_fournisseurs() as b
  join public.commandes_fournisseurs as c on c.id = b.id
  left join public.simulations_objectif as s on s.id = c.simulation_id
  order by c.created_at desc
$function$;

create function public.marquer_bon_fournisseur_paye(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_bon public.commandes_fournisseurs%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut = 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Un bon annulé ne peut pas être marqué payé';
  end if;
  if not v_bon.payee then
    update public.commandes_fournisseurs set payee = true, updated_at = clock_timestamp()
    where id = p_commande_id;
  end if;
end
$function$;
revoke all on function public.marquer_bon_fournisseur_paye(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_bon_fournisseur_paye(uuid) to authenticated;

create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
  select to_jsonb(s) || jsonb_build_object(
    'ca_realise', ca.total, 'cout_achat_usd', achat.usd, 'cout_achat_fcfa', achat.fcfa,
    'verrouillee', exists (
      select 1 from public.commandes_fournisseurs as c
      where c.simulation_id = s.id and c.statut <> 'ANNULEE'
        and (c.payee or c.verrouillage_anticipe)
    ),
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end
  )
  from public.simulations_objectif as s
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from public.ventes as v
    where v.annulee_le is null
      and v.created_at >= (s.debut::timestamp at time zone 'Africa/Douala')
      and v.created_at <= now()
  ) as ca
  cross join lateral (
    select
      coalesce(sum(l.quantite * l.prix_achat_usd_snapshot) filter (
        where l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is not null
      ), 0) as usd,
      coalesce(sum(l.quantite::bigint * l.prix_achat) filter (
        where not (l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is not null)
      ), 0) as fcfa
    from public.simulations_objectif_lignes as l where l.simulation_id = s.id
  ) as achat
  order by s.created_at desc;
end
$function$;

create function public.modifier_bon_fournisseur(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ancienne public.commandes_fournisseurs_lignes%rowtype;
  v_article public.articles%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_item jsonb;
  v_code text;
  v_quantite integer;
  v_prix numeric;
  v_prix_fcfa integer;
  v_prix_vente integer;
  v_prix_usd numeric;
  v_taux numeric;
  v_taux_ligne numeric;
  v_nom_fournisseur text;
  v_codes_anciens text[];
  v_total numeric := 0;
  v_total_fcfa bigint := 0;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir au moins un article';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) as i(value)
    group by nullif(btrim(i.value ->> 'code'), '')
    having nullif(btrim(i.value ->> 'code'), '') is null or count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Code-barres invalide ou dupliqué';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut = 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Un bon annulé ne peut pas être modifié';
  end if;
  if p_version is null or p_version is distinct from v_bon.updated_at then
    raise exception using errcode = '55000', message = 'Le bon a changé. Actualisez-le avant de le modifier';
  end if;
  if v_bon.simulation_id is not null then
    select * into v_simulation from public.simulations_objectif
    where id = v_bon.simulation_id for update;
    if not found or v_simulation.annulee_le is not null then
      raise exception using errcode = '55000', message = 'Simulation associée indisponible';
    end if;
  end if;
  select array_agg(code) into v_codes_anciens
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  if exists (
    select 1 from public.commandes_fournisseurs_lignes as l
    where l.commande_id = p_commande_id and l.qte_recue > 0
      and not exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
        where btrim(i.value ->> 'code') = l.code)
  ) then
    raise exception using errcode = '22023', message = 'Un article déjà réceptionné ne peut pas être retiré';
  end if;
  select f.nom into v_nom_fournisseur from public.fournisseurs as f where f.id = v_bon.fournisseur_id;
  select taux into v_taux from app_private.taux_change_usd where id;
  if v_bon.simulation_id is not null then
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
    update public.simulations_objectif_lignes as l set a_commander = 0
    where l.simulation_id = v_bon.simulation_id
      and l.code = any(coalesce(v_codes_anciens, array[]::text[]))
      and not exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
        where btrim(i.value ->> 'code') = l.code);
  end if;
  delete from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id
    and not exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
      where btrim(i.value ->> 'code') = l.code);
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_item ->> 'code');
    if coalesce(v_item ->> 'quantite', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_devise', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
      raise exception using errcode = '22023', message = 'Quantité ou prix invalide';
    end if;
    v_quantite := (v_item ->> 'quantite')::integer;
    v_prix := (v_item ->> 'prix_devise')::numeric;
    if v_quantite <= 0 or v_prix > 1000000000000
      or (v_bon.devise = 'FCFA' and v_prix <> trunc(v_prix)) then
      raise exception using errcode = '22023', message = 'Quantité ou prix invalide';
    end if;
    select * into v_ancienne from public.commandes_fournisseurs_lignes
    where commande_id = p_commande_id and code = v_code for update;
    if found then
      select * into v_article from public.articles where id = v_ancienne.article_id;
      if v_quantite < v_ancienne.qte_recue
        or (v_bon.statut = 'RECUE' and v_quantite > v_ancienne.qte_commandee) then
        raise exception using errcode = '22023',
          message = 'La quantité ne doit pas contredire les unités déjà réceptionnées';
      end if;
    else
      select * into v_article from public.articles
      where code = v_code and actif is true and fournisseur_id = v_bon.fournisseur_id for share;
      if not found or v_bon.statut = 'RECUE' then
        raise exception using errcode = '22023',
          message = 'Article inactif, d’un autre fournisseur ou réception déjà terminée';
      end if;
      if v_bon.simulation_id is not null and v_article.prix_vente <= 0
        and not exists (select 1 from public.simulations_objectif_lignes
          where simulation_id = v_bon.simulation_id and code = v_code) then
        raise exception using errcode = '22023', message = 'Définissez un prix de vente pour le nouvel article';
      end if;
    end if;
    if v_bon.devise = 'FCFA' then
      if v_prix > 2147483647 then
        raise exception using errcode = '22003', message = 'Prix trop élevé';
      end if;
      v_prix_fcfa := v_prix::integer;
      v_prix_usd := null;
      v_taux_ligne := null;
    elsif v_ancienne.id is not null
      and v_prix = coalesce(v_ancienne.prix_devise, v_ancienne.prix_achat) then
      v_prix_fcfa := v_ancienne.prix_achat;
      v_prix_usd := v_ancienne.prix_devise;
      v_taux_ligne := null;
    elsif v_taux is null and v_prix = v_article.prix_achat_usd
      and (v_prix = 0 or v_article.prix_achat > 0) then
      v_prix_fcfa := v_article.prix_achat;
      v_prix_usd := v_prix;
      v_taux_ligne := null;
    else
      if v_taux is null or round(v_prix * v_taux) > 2147483647 then
        raise exception using errcode = '22023', message = 'Taux USD manquant ou prix converti trop élevé';
      end if;
      v_prix_fcfa := round(v_prix * v_taux)::integer;
      v_prix_usd := v_prix;
      v_taux_ligne := v_taux;
    end if;
    v_total := v_total + v_quantite::numeric * v_prix;
    v_total_fcfa := v_total_fcfa + v_quantite::bigint * v_prix_fcfa;
    if v_total_fcfa > 2147483647 then
      raise exception using errcode = '22003', message = 'Total du bon trop élevé';
    end if;
    if v_ancienne.id is not null then
      update public.commandes_fournisseurs_lignes
      set qte_commandee = v_quantite, prix_achat = v_prix_fcfa,
          prix_devise = case when v_bon.devise = 'USD' and v_prix_usd is null
            then null else v_prix end
      where id = v_ancienne.id;
    else
      insert into public.commandes_fournisseurs_lignes(
        commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise
      ) values (p_commande_id, v_article.id, v_code, v_article.nom, v_quantite, v_prix_fcfa, v_prix);
    end if;
    if v_bon.simulation_id is not null then
      select l.prix_vente into v_prix_vente
      from public.simulations_objectif_lignes as l
      where l.simulation_id = v_bon.simulation_id and l.code = v_code;
      v_prix_vente := coalesce(v_prix_vente, v_article.prix_vente);
      if v_prix_vente <= 0 then
        raise exception using errcode = '22023', message = 'Prix de vente manquant';
      end if;
      insert into public.simulations_objectif_lignes(
        simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente,
        stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
        fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot,
        prix_achat_usd_snapshot, taux_usd_snapshot
      ) values (
        v_bon.simulation_id, v_article.id, v_code, v_article.nom, v_article.image_url,
        v_prix_fcfa, v_prix_vente, v_article.quantite,
        0, 0, 0, v_quantite, 0, 0,
        v_bon.fournisseur_id, v_nom_fournisseur, v_bon.devise, v_prix_usd, v_taux_ligne
      ) on conflict (simulation_id, code) do update set
        a_commander = excluded.a_commander, prix_achat = excluded.prix_achat,
        cout_total = excluded.prix_achat::bigint * simulations_objectif_lignes.quantite,
        fournisseur_id_snapshot = excluded.fournisseur_id_snapshot,
        fournisseur_nom_snapshot = excluded.fournisseur_nom_snapshot,
        devise_achat_snapshot = excluded.devise_achat_snapshot,
        prix_achat_usd_snapshot = excluded.prix_achat_usd_snapshot,
        taux_usd_snapshot = coalesce(excluded.taux_usd_snapshot, simulations_objectif_lignes.taux_usd_snapshot);
    end if;
  end loop;
  update public.commandes_fournisseurs
  set total = v_total_fcfa::integer, total_devise = v_total, updated_at = clock_timestamp()
  where id = p_commande_id;
  if v_bon.simulation_id is not null then
    update public.simulations_objectif as s
    set cout_achat_total = t.cout, revenu_prevu_total = t.revenu, quantite_totale = t.quantite
    from (select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
      sum(quantite)::integer as quantite from public.simulations_objectif_lignes
      where simulation_id = v_bon.simulation_id) as t
    where s.id = v_bon.simulation_id;
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
  end if;
end
$function$;
revoke all on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  to authenticated;

create function public.modifier_bon_petite_quantite(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb, p_nouveau_debut date
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ancien_total bigint;
  v_nouveau_total bigint;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste des articles invalide';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found or v_bon.simulation_id is null then
    raise exception using errcode = '22023', message = 'Bon associé à une simulation introuvable';
  end if;
  select sum(qte_commandee) into v_ancien_total
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  select sum(l.quantite) into v_nouveau_total
  from jsonb_to_recordset(p_lignes) as l(quantite integer);
  if v_ancien_total is null or v_ancien_total < 100
    or v_nouveau_total is null or v_nouveau_total <= 0 or v_nouveau_total >= 100 then
    raise exception using errcode = '22023', message = 'Le bon doit passer sous le seuil de 100 unités';
  end if;
  perform public.modifier_bon_fournisseur(p_commande_id, p_version, p_lignes);
  update public.commandes_fournisseurs set verrouillage_anticipe = true
  where id = p_commande_id;
  perform app_private.decaler_simulation_bon(v_bon.simulation_id, p_nouveau_debut);
end
$function$;
revoke all on function public.modifier_bon_petite_quantite(uuid, timestamptz, jsonb, date)
  from public, anon, authenticated;
grant execute on function public.modifier_bon_petite_quantite(uuid, timestamptz, jsonb, date)
  to authenticated;

create or replace function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_verrouille boolean;
  v_id uuid;
  v_version timestamptz;
  v_lignes jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select bon_commande_cree into v_verrouille
  from public.simulations_objectif where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_verrouille then
    raise exception using errcode = '55000', message = 'Un bon est déjà associé à cette simulation';
  end if;
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  v_id := (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs set simulation_id = p_simulation_id
  where id = v_id returning updated_at into v_version;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  select jsonb_agg(jsonb_build_object(
    'code', l.code, 'quantite', l.qte_commandee,
    'prix_devise', coalesce(l.prix_devise, l.prix_achat)
  )) into v_lignes from public.commandes_fournisseurs_lignes as l where l.commande_id = v_id;
  perform public.modifier_bon_fournisseur(v_id, v_version, v_lignes);
  return v_result;
end
$function$;