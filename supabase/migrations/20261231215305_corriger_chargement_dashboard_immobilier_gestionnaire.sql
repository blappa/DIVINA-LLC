-- Les anciennes applications appellent cette maintenance au chargement du tableau
-- de bord. Un gestionnaire autorisé consulte les échéances déjà créées; il ne doit
-- pas déclencher leurs INSERT ni contourner la validation du propriétaire.
create or replace function public.generer_echeances_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_proprietaire uuid := p_proprietaire_id;
  v_aujourd_hui date := (now() at time zone 'Africa/Douala')::date;
  v_nombre integer;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR','GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Accès immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_proprietaire is null then
    v_proprietaire := v_employe;
  end if;
  if v_proprietaire is null
    or not app_private.immobilier_autorise_proprietaire(v_proprietaire) then
    raise exception using errcode = '42501', message = 'Module immobilier désactivé.';
  end if;

  -- Vérifier les droits avant de neutraliser cet ancien appel de maintenance.
  if v_role = 'GESTIONNAIRE' then
    return 0;
  end if;

  insert into public.immobilier_echeances (
    proprietaire_id, contrat_id, locataire_id, logement_id,
    periode_debut, periode_fin, date_limite, montant_attendu
  )
  select c.proprietaire_id, c.id, c.locataire_id, c.logement_id,
    case when c.frequence = 'TOTALITE' then c.date_debut else serie.date_debut::date end,
    case when c.frequence = 'TOTALITE' then c.date_fin
      else (serie.date_debut::date + make_interval(months => serie_info.intervalle_mois)
        - interval '1 day')::date end,
    serie.date_debut::date,
    case when c.frequence = 'TOTALITE' then c.loyer_mensuel * reprise.mois_contrat
      else c.loyer_mensuel * serie_info.intervalle_mois end
  from public.immobilier_contrats c
  join public.immobilier_logements g on g.id = c.logement_id
    and g.proprietaire_id = c.proprietaire_id and g.archive is false
  cross join lateral (
    select coalesce((
      select d.prochaine_echeance
      from public.immobilier_periodes_desactivation d
      where d.logement_id = c.logement_id
        and d.proprietaire_id = c.proprietaire_id
        and d.reactive_le is not null and d.prochaine_echeance is not null
      order by d.reactive_le desc limit 1
    ), coalesce(c.premiere_echeance, c.date_fin))
      as premiere_echeance,
      greatest(
        extract(year from age(c.date_fin + 1, c.date_debut))::integer * 12
        + extract(month from age(c.date_fin + 1, c.date_debut))::integer
        + case when extract(day from age(c.date_fin + 1, c.date_debut)) > 0 then 1 else 0 end,
        1
      ) as mois_contrat
  ) reprise
  cross join lateral generate_series(
    reprise.premiere_echeance::timestamp,
    case when c.frequence = 'TOTALITE' then reprise.premiere_echeance::timestamp
      else least(coalesce((c.date_fin - 1)::timestamp,
          v_aujourd_hui + interval '18 months'),
        v_aujourd_hui + interval '18 months')::timestamp end,
    make_interval(months => case c.frequence
      when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3 when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12 when 'PERSONNALISEE' then c.intervalle_mois else 1 end)
  ) as serie(date_debut)
  cross join lateral (
    select case c.frequence
      when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3 when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12 when 'PERSONNALISEE' then c.intervalle_mois else 1 end
      as intervalle_mois
  ) as serie_info
  where c.proprietaire_id = v_proprietaire and c.statut = 'ACTIF'
    and c.archive is false
    and reprise.premiere_echeance <= coalesce(c.date_fin, v_aujourd_hui + interval '18 months')
    and not exists (
      select 1 from public.immobilier_periodes_desactivation d
      where d.logement_id = c.logement_id
        and d.proprietaire_id = c.proprietaire_id
        and serie.date_debut::date >= (d.desactive_le at time zone 'Africa/Douala')::date
        and serie.date_debut::date < coalesce(
          (d.reactive_le at time zone 'Africa/Douala')::date,
          v_aujourd_hui + 1
        )
    )
  on conflict (contrat_id, periode_debut) do nothing;
  get diagnostics v_nombre = row_count;
  return v_nombre;
end
$function$;

revoke all on function public.generer_echeances_immobilier(uuid) from public, anon;
grant execute on function public.generer_echeances_immobilier(uuid) to authenticated;
