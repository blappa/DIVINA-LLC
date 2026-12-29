create function public.dashboard_ca_detail_administrateur_groupe(
  p_groupe_id uuid, p_mois date, p_periode text, p_date date
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_aujourdhui date := (now() at time zone 'Africa/Douala')::date;
  v_semaine date := date_trunc('week', v_aujourdhui::timestamp)::date;
  v_mois_courant date := date_trunc('month', v_aujourdhui::timestamp)::date;
  v_annee date := date_trunc('year', v_aujourdhui::timestamp)::date;
  v_mois date;
  v_debut date;
  v_fin date;
  v_debut_precedent date;
  v_duree interval;
  v_benefice bigint;
  v_resultat jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.actif is true and e.role = 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id
  ) or p_mois is null or not isfinite(p_mois)
    or p_date is null or not isfinite(p_date) or p_date > v_aujourdhui
    or p_periode is null or p_periode not in ('week', 'month', 'year') then
    raise exception using errcode = '22023', message = 'Groupe ou période invalide.';
  end if;
  v_mois := date_trunc('month', p_mois::timestamp)::date;
  v_debut := date_trunc(p_periode, p_date::timestamp)::date;
  v_duree := case p_periode when 'week' then interval '7 days'
    when 'month' then interval '1 month' else interval '1 year' end;
  v_fin := (v_debut + v_duree)::date;
  v_debut_precedent := (v_debut - v_duree)::date;

  with mouvements as (
    select coalesce(m.date_comptable, c.cree_le, m.created_at at time zone 'UTC') as date_comptable,
      case when m.montant < 0 then null
        when m.type = 'VERSEMENT' then m.montant else -m.montant end::bigint as total
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = coalesce(m.commande_id, m.reference_vente_id)
    where m.groupe_id = p_groupe_id and m.type in ('VERSEMENT', 'RETRAIT')
      and (m.source_transaction = 'IMMOBILIER' or m.commande_id is not null
        or m.reference_vente_id is not null or nullif(btrim(m.numero_commande), '') is not null)
    union all
    select coalesce(c.cree_le, v.created_at),
      case when v.total < 0 then null else v.total::bigint end
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where (m.commande_id = v.commande_vente_id or m.reference_vente_id = v.commande_vente_id)
          and m.type = 'VERSEMENT'
      ))
  ), jours as (
    select (date_comptable at time zone 'Africa/Douala')::date as jour,
      sum(total)::bigint as total, bool_or(total is null) as invalide
    from mouvements
    where date_comptable >=
      (least(v_annee, v_semaine, v_mois, v_debut_precedent)::timestamp at time zone 'Africa/Douala')
      and date_comptable <
      (greatest(v_annee + interval '1 year', v_semaine + interval '7 days',
        v_mois + interval '1 month', v_fin::timestamp) at time zone 'Africa/Douala')
    group by 1
  ), ventes_jour as (
    select (coalesce(c.cree_le, v.created_at) at time zone 'Africa/Douala')::date as jour,
      count(distinct v.commande_vente_id)::integer as commandes,
      coalesce(sum(v.qte), 0)::bigint as quantite
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and coalesce(c.cree_le, v.created_at) >=
        (v_mois::timestamp at time zone 'Africa/Douala')
      and coalesce(c.cree_le, v.created_at) <
        ((v_mois + interval '1 month')::timestamp at time zone 'Africa/Douala')
    group by 1
  )
  select jsonb_build_object(
    'montant_invalide', coalesce(bool_or(j.invalide), false),
    'ca_semaine', coalesce(sum(j.total) filter (
      where j.jour >= v_semaine and j.jour < v_semaine + 7), 0),
    'ca_mois', coalesce(sum(j.total) filter (
      where j.jour >= v_mois_courant and j.jour < v_mois_courant + interval '1 month'), 0),
    'ca_annee', coalesce(sum(j.total) filter (
      where j.jour >= v_annee and j.jour < v_annee + interval '1 year'), 0),
    'ca_periode', coalesce(sum(j.total) filter (
      where j.jour >= v_debut and j.jour < v_fin), 0),
    'ca_precedent', coalesce(sum(j.total) filter (
      where j.jour >= v_debut_precedent and j.jour < v_debut), 0),
    'jours', coalesce(jsonb_agg(jsonb_build_object(
      'date', j.jour,
      'total', j.total,
      'commandes', coalesce(vj.commandes, 0),
      'quantite', coalesce(vj.quantite, 0)
    ) order by j.jour) filter (
      where j.jour >= v_mois and j.jour < v_mois + interval '1 month'), '[]'::jsonb)
  ) into v_resultat
  from jours j
  left join ventes_jour vj on vj.jour = j.jour;

  if (v_resultat ->> 'montant_invalide')::boolean then
    raise exception using errcode = '22023', message = 'Montant de chiffre d’affaires invalide.';
  end if;
  -- Même bénéfice net que dans le tableau de bord, pour la période affichée.
  with ventes as (
    select case
      when bool_or(v.total is null or v.total < 0 or v.cout is null or v.cout < 0) then null
      else coalesce(sum(v.total::bigint - v.cout), 0) end as benefice
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and coalesce(c.cree_le, v.created_at) >= (v_debut::timestamp at time zone 'Africa/Douala')
      and coalesce(c.cree_le, v.created_at) < (least(v_fin, v_aujourdhui + 1)::timestamp at time zone 'Africa/Douala')
  ), depenses as (
    select case when bool_or(d.montant is null or d.montant < 0) then null
      else coalesce(sum(d.montant), 0) end as total
    from public.depenses d
    join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
    where dg.groupe_id = p_groupe_id and d.statut_validation = 'VALIDEE'
      and d.date_depense >= v_debut and d.date_depense < least(v_fin, v_aujourdhui + 1)
  )
  select ventes.benefice - depenses.total into v_benefice from ventes cross join depenses;

  return (v_resultat - 'montant_invalide') || jsonb_build_object('benefice_net', v_benefice);
end
$function$;

revoke all on function public.dashboard_ca_detail_administrateur_groupe(uuid, date, text, date)
  from public, anon, authenticated;
grant execute on function public.dashboard_ca_detail_administrateur_groupe(uuid, date, text, date)
  to authenticated;

-- Les versions déjà installées continuent d'utiliser le même contrat.
create or replace function public.dashboard_ca_administrateur_groupe(p_groupe_id uuid, p_mois date)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $function$
  select public.dashboard_ca_detail_administrateur_groupe(
    p_groupe_id, p_mois, 'month', (now() at time zone 'Africa/Douala')::date
  ) - array['ca_periode', 'ca_precedent', 'benefice_net'];
$function$;
