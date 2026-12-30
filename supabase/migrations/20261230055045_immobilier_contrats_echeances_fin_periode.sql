-- Preserve the configured due date for lump-sum contracts and exclude the handover date from new recurring schedules.
create or replace function app_private.corriger_montant_echeance_totalite()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_contrat public.immobilier_contrats%rowtype;
begin
  select c.* into v_contrat from public.immobilier_contrats c
  where c.id = new.contrat_id;
  if found and v_contrat.frequence = 'TOTALITE' then
    new.montant_attendu := v_contrat.loyer_mensuel
      * app_private.mois_duree_contrat(v_contrat.date_debut, v_contrat.date_fin);
    new.periode_debut := v_contrat.date_debut;
    new.periode_fin := v_contrat.date_fin;
    new.date_limite := coalesce(v_contrat.premiere_echeance, v_contrat.date_fin);
  end if;
  return new;
end
$function$;

create or replace function public.creer_contrat_immobilier_avec_versement(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_logement_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_versement_confirme boolean
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_intervalle integer;
  v_mois_contrat integer;
  v_contract uuid;
  v_total bigint;
  v_rest bigint;
  v_part bigint;
  v_due record;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Action immobilière non autorisée.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then v_owner := v_employee; end if;
  if v_owner is null or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;
  v_mois_contrat := app_private.mois_duree_contrat(p_date_debut, p_date_fin);
  v_intervalle := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_mois_contrat else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    ) or p_date_debut is null or p_date_fin is null
    or p_premiere_echeance is null or p_date_versement is null
    or p_date_fin < p_date_debut
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < p_date_debut or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin)
    or p_loyer_mensuel is null or p_loyer_mensuel <= 0
    or p_montant_caution is null or p_montant_caution < 0
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_montant_verse is null or p_montant_verse < 0
    or (coalesce(p_versement_confirme, false)
      and p_montant_verse < p_loyer_mensuel * v_intervalle) then
    raise exception using errcode = '22023',
      message = 'Dates ou montants invalides. Le versement initial doit couvrir la séquence choisie.';
  end if;
  if not exists (
    select 1 from public.immobilier_logements g
    where g.id = p_logement_id and g.proprietaire_id = v_owner and g.archive is false
  ) or not exists (
    select 1 from public.immobilier_locataires l
    where l.id = p_locataire_id and l.proprietaire_id = v_owner
      and l.logement_id = p_logement_id and l.archive is false
  ) then
    raise exception using errcode = '23503', message = 'Locataire ou logement actif introuvable.';
  end if;

  insert into public.immobilier_contrats (
    proprietaire_id, locataire_id, logement_id, date_debut, date_fin,
    premiere_echeance, loyer_mensuel, montant_caution, frequence,
    index_eau, index_electricite, versement_initial_annonce,
    date_versement_initial, versement_initial_confirme, statut
  ) values (
    v_owner, p_locataire_id, p_logement_id, p_date_debut, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    p_index_eau, p_index_electricite, p_montant_verse, p_date_versement,
    coalesce(p_versement_confirme, false),
    case when p_date_fin < v_today then 'TERMINE' else 'ACTIF' end
  ) returning id into v_contract;

  if p_frequence = 'TOTALITE' then
    insert into public.immobilier_echeances (
      proprietaire_id, contrat_id, locataire_id, logement_id,
      periode_debut, periode_fin, date_limite, montant_attendu
    ) values (
      v_owner, v_contract, p_locataire_id, p_logement_id,
      p_date_debut, p_date_fin, p_date_fin, p_loyer_mensuel * v_mois_contrat
    );
  else
    insert into public.immobilier_echeances (
      proprietaire_id, contrat_id, locataire_id, logement_id,
      periode_debut, periode_fin, date_limite, montant_attendu
    )
    select v_owner, v_contract, p_locataire_id, p_logement_id,
      s.periode::date,
      (s.periode::date + make_interval(months => v_intervalle) - interval '1 day')::date,
      s.periode::date, p_loyer_mensuel * v_intervalle
    from generate_series(
      p_premiere_echeance::timestamp, (p_date_fin - 1)::timestamp,
      make_interval(months => v_intervalle)
    ) s(periode);
  end if;
  select coalesce(sum(e.montant_attendu), 0)::bigint into v_total
  from public.immobilier_echeances e where e.contrat_id = v_contract;
  if coalesce(p_versement_confirme, false) and p_montant_verse > v_total then
    raise exception using errcode = '22023',
      message = 'Le versement dépasse le montant total attendu du contrat.';
  end if;
  v_rest := case when coalesce(p_versement_confirme, false)
    then p_montant_verse else 0 end;
  for v_due in
    select e.id, e.montant_attendu from public.immobilier_echeances e
    where e.contrat_id = v_contract order by e.date_limite
  loop
    exit when v_rest <= 0;
    v_part := least(v_rest, v_due.montant_attendu);
    perform public.enregistrer_paiement_immobilier(
      p_cle_operation := gen_random_uuid(), p_proprietaire_id := v_owner,
      p_locataire_id := p_locataire_id, p_logement_id := p_logement_id,
      p_echeance_id := v_due.id, p_facture_id := null, p_nature := 'LOYER',
      p_sens := 'ENTREE', p_montant := v_part,
      p_date_paiement := p_date_versement, p_periode_debut := null,
      p_periode_fin := null, p_mode_paiement := p_mode_paiement,
      p_reference_transaction := p_reference_versement,
      p_justificatif_path := null, p_observations := 'Versement initial du contrat',
      p_remboursement_de := null
    );
    v_rest := v_rest - v_part;
  end loop;
  if v_rest > 0 then
    raise exception using errcode = '22023',
      message = 'Le versement ne peut pas être réparti sur les échéances du contrat.';
  end if;
  return v_contract;
end
$function$;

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

-- A validated creation is represented by its actual contract in the tenant profile.
-- Keep the source action for audit while excluding the duplicate display row.
create or replace function public.actions_immobilier_historique()
returns table (
  id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, donnees_rejetees jsonb, statut text,
  motif_refus text, soumise_le timestamptz, traitee_le timestamptz
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  return query
    select a.id, a.proprietaire_id, a.gestionnaire_id, a.type_action,
      a.titre, a.details, a.donnees, a.donnees_rejetees, a.statut,
      a.motif_refus, a.soumise_le, a.traitee_le
    from public.immobilier_actions_gestionnaires a
    where (
      (v_role = 'GESTIONNAIRE' and a.gestionnaire_id = v_employee)
      or (v_role = 'PROPRIETAIRE' and a.proprietaire_id = v_employee)
      or (v_role = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    ) and not (
      a.statut = 'VALIDEE'
      and a.type_action in ('CONTRAT_INITIAL','CONTRAT_CREER','CONTRAT_PROLONGER')
      and exists (
        select 1 from public.immobilier_contrats c
        where c.proprietaire_id = a.proprietaire_id and c.archive is false
          and c.date_fin::text = a.donnees->>'date_fin'
          and (
            (c.locataire_id::text = a.donnees->>'locataire_id'
              and c.date_debut::text = a.donnees->>'date_debut')
            or (a.type_action = 'CONTRAT_PROLONGER'
              and c.contrat_precedent_id::text = a.donnees->>'contrat_precedent_id')
          )
      )
    )
    order by a.soumise_le desc, a.id desc;
end
$function$;

revoke all on function public.actions_immobilier_historique()
  from public, anon, authenticated;
grant execute on function public.actions_immobilier_historique() to authenticated;

notify pgrst, 'reload schema';
