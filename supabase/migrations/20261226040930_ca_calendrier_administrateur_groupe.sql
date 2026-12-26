create function public.dashboard_ca_administrateur_groupe(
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
    select coalesce(c.cree_le, m.created_at at time zone 'UTC') as date_comptable,
      case when m.montant < 0 then null
        when m.type = 'VERSEMENT' then m.montant else -m.montant end::bigint as total
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = m.commande_id
    where m.groupe_id = p_groupe_id and m.type in ('VERSEMENT', 'RETRAIT')
    union all
    select coalesce(c.cree_le, v.created_at),
      case when v.total < 0 then null else v.total::bigint end
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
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
  )
  select jsonb_build_object(
    'montant_invalide', coalesce(bool_or(invalide), false),
    'ca_semaine', coalesce(sum(total) filter (
      where jour >= v_semaine and jour < v_semaine + 7), 0),
    'ca_mois', coalesce(sum(total) filter (
      where jour >= v_mois_courant and jour < v_mois_courant + interval '1 month'), 0),
    'ca_annee', coalesce(sum(total) filter (
      where jour >= v_annee and jour < v_annee + interval '1 year'), 0),
    'jours', coalesce(jsonb_agg(jsonb_build_object('date', jour, 'total', total)
      order by jour) filter (
        where jour >= v_mois and jour < v_mois + interval '1 month'), '[]'::jsonb)
  ) into v_resultat from jours;
  if (v_resultat ->> 'montant_invalide')::boolean then
    raise exception using errcode = '22023', message = 'Montant de chiffre d’affaires invalide.';
  end if;
  return v_resultat - 'montant_invalide';
end
$function$;

revoke all on function public.dashboard_ca_administrateur_groupe(uuid, date)
  from public, anon, authenticated;
grant execute on function public.dashboard_ca_administrateur_groupe(uuid, date)
  to authenticated;

notify pgrst, 'reload schema';