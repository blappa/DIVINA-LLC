-- Les mouvements de trésorerie commerciale entrent dans le CA lorsqu'ils
-- sont rattachés à une vente. Les références historiques restent utilisables.
create or replace function public.obtenir_mouvements_ca()
returns table (id uuid, created_at timestamptz, total bigint)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select m.id, coalesce(c.cree_le, m.created_at at time zone 'UTC'),
    case m.type when 'VERSEMENT' then m.montant else -m.montant end
  from public.tresorerie_mouvements m
  left join public.commandes_vente c on c.id = coalesce(m.commande_id, m.reference_vente_id)
  where m.type in ('VERSEMENT', 'RETRAIT')
    and m.source_transaction = 'COMMERCE'
    and (m.commande_id is not null or m.reference_vente_id is not null
      or nullif(btrim(m.numero_commande), '') is not null)
    and app_private.groupe_visible(m.groupe_id)
  union all
  select v.id, coalesce(c.cree_le, v.created_at), v.total::bigint
  from public.ventes v
  left join public.commandes_vente c on c.id = v.commande_vente_id
  where v.annulee_le is null
    and app_private.groupe_visible(coalesce(
      c.groupe_id, app_private.groupe_employe(v.vendeuse_id)))
    and (v.commande_vente_id is null or not exists (
      select 1 from public.tresorerie_mouvements m
      where (m.commande_id = v.commande_vente_id or m.reference_vente_id = v.commande_vente_id)
        and m.type = 'VERSEMENT'
        and m.source_transaction = 'COMMERCE'));
end
$function$;

create or replace function public.dashboard_ca_administrateur_groupe(
  p_groupe_id uuid, p_mois date
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_semaine date := date_trunc('week', now() at time zone 'Africa/Douala')::date;
  v_mois_courant date := date_trunc('month', now() at time zone 'Africa/Douala')::date;
  v_annee date := date_trunc('year', now() at time zone 'Africa/Douala')::date;
  v_mois date;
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
  ) or p_mois is null then
    raise exception using errcode = '22023', message = 'Groupe ou mois invalide.';
  end if;
  v_mois := date_trunc('month', p_mois::timestamp)::date;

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
      (least(v_annee, v_semaine, v_mois)::timestamp at time zone 'Africa/Douala')
      and date_comptable <
      (greatest(v_annee + interval '1 year', v_semaine + interval '7 days',
        v_mois + interval '1 month') at time zone 'Africa/Douala')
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
  return v_resultat - 'montant_invalide';
end
$function$;
