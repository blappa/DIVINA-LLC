-- Count contract months from the month difference between the two boundary
-- dates. The contract day is the anchor for due dates; a partial final cycle
-- only bills the months remaining before the contract end.
create or replace function app_private.date_au_jour_ancre(
  p_ancre date,
  p_date_mois date
)
returns date
language sql
immutable
strict
set search_path = ''
as $function$
  select date_trunc('month', p_date_mois::timestamp)::date
    + least(
      extract(day from p_ancre)::integer,
      extract(day from (
        date_trunc('month', p_date_mois::timestamp)
          + interval '1 month - 1 day'
      ))::integer
    ) - 1
$function$;

create or replace function app_private.mois_duree_contrat(
  p_date_debut date,
  p_date_fin date
)
returns integer
language sql
immutable
strict
set search_path = ''
as $function$
  select greatest(
    (extract(year from p_date_fin)::integer
      - extract(year from p_date_debut)::integer) * 12
      + extract(month from p_date_fin)::integer
      - extract(month from p_date_debut)::integer,
    1
  )
$function$;

create or replace function app_private.ancrer_echeance_au_jour_contrat()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_date_debut date;
  v_date_fin date;
  v_premiere_echeance date;
  v_frequence text;
  v_intervalle integer;
  v_loyer bigint;
  v_date_source date;
  v_decalage_mois integer;
  v_debut_mois date;
  v_jour integer;
  v_date_attendue date;
  v_fin_exclusive date;
begin
  if new.contrat_id is null then
    return new;
  end if;

  select c.date_debut, c.date_fin, c.premiere_echeance, c.frequence,
    c.intervalle_mois, c.loyer_mensuel
  into v_date_debut, v_date_fin, v_premiere_echeance, v_frequence,
    v_intervalle, v_loyer
  from public.immobilier_contrats c
  where c.id = new.contrat_id
    and c.proprietaire_id = new.proprietaire_id;

  if not found or v_frequence = 'TOTALITE'
    or v_date_debut is null or v_date_fin is null
    or v_premiere_echeance is null then
    return new;
  end if;

  v_intervalle := case v_frequence
    when 'BIMENSUELLE' then 2
    when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6
    when 'ANNUELLE' then 12
    when 'PERSONNALISEE' then greatest(coalesce(v_intervalle, 1), 1)
    else 1
  end;
  v_date_source := coalesce(new.date_limite, new.periode_debut);
  if v_date_source is null then
    return new;
  end if;

  v_decalage_mois :=
    (extract(year from v_date_source)::integer
      - extract(year from v_premiere_echeance)::integer) * 12
    + extract(month from v_date_source)::integer
      - extract(month from v_premiere_echeance)::integer;
  if v_decalage_mois < 0 or mod(v_decalage_mois, v_intervalle) <> 0 then
    return new;
  end if;

  v_debut_mois := (
    date_trunc('month', v_premiere_echeance::timestamp)
      + make_interval(months => v_decalage_mois)
  )::date;
  v_jour := least(
    extract(day from v_date_debut)::integer,
    extract(day from (v_debut_mois + interval '1 month' - interval '1 day'))::integer
  );
  v_date_attendue := v_debut_mois + v_jour - 1;
  v_fin_exclusive := least(
    v_date_fin,
    (v_date_attendue::timestamp + make_interval(months => v_intervalle))::date
  );

  if v_fin_exclusive <= v_date_attendue then
    raise exception using errcode = '22023',
      message = 'Une échéance doit commencer avant la fin du contrat.';
  end if;

  new.date_limite := v_date_attendue;
  new.periode_debut := v_date_attendue;
  new.periode_fin := v_fin_exclusive - 1;
  new.montant_attendu := v_loyer
    * app_private.mois_duree_contrat(v_date_attendue, v_fin_exclusive);
  return new;
end
$function$;

drop trigger if exists ancrer_echeance_au_jour_contrat
  on public.immobilier_echeances;
create trigger ancrer_echeance_au_jour_contrat
before insert or update of contrat_id, periode_debut, periode_fin,
  date_limite, montant_attendu
on public.immobilier_echeances
for each row
execute function app_private.ancrer_echeance_au_jour_contrat();

create or replace function app_private.synchroniser_facture_echeance()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.periode_debut is distinct from old.periode_debut
    or new.periode_fin is distinct from old.periode_fin
    or new.date_limite is distinct from old.date_limite then
    update public.immobilier_factures f
    set periode_debut = new.periode_debut,
        periode_fin = new.periode_fin,
        date_limite = new.date_limite,
        updated_at = now()
    where f.echeance_id = new.id
      and f.proprietaire_id = new.proprietaire_id;
    update public.immobilier_paiements p
    set periode_debut = new.periode_debut,
        periode_fin = new.periode_fin
    where p.proprietaire_id = new.proprietaire_id
      and (p.echeance_id = new.id or p.facture_id in (
        select f.id from public.immobilier_factures f
        where f.echeance_id = new.id
          and f.proprietaire_id = new.proprietaire_id
      ))
      and (p.periode_debut is distinct from new.periode_debut
        or p.periode_fin is distinct from new.periode_fin);
  end if;
  return new;
end
$function$;

drop trigger if exists synchroniser_facture_echeance
  on public.immobilier_echeances;
create trigger synchroniser_facture_echeance
after update of periode_debut, periode_fin, date_limite
on public.immobilier_echeances
for each row
execute function app_private.synchroniser_facture_echeance();

create or replace function public.modifier_contrat_immobilier(
  p_contrat_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_index_eau numeric,
  p_index_electricite numeric
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_created_at timestamptz;
  v_confirmed boolean;
  v_intervalle_config integer;
  v_intervalle integer;
  v_months integer;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Modification de contrat refusée.';
  end if;
  select c.proprietaire_id, c.created_at, c.confirme_par_proprietaire,
    c.intervalle_mois
  into v_owner, v_created_at, v_confirmed, v_intervalle_config
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and v_confirmed then
    raise exception using errcode = '42501',
      message = 'Le propriétaire a confirmé ce contrat; le gestionnaire ne peut plus le modifier.';
  end if;
  if v_role = 'PROPRIETAIRE' and now() > v_created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Après 24 heures, seul l’administrateur peut modifier ce contrat.';
  end if;
  if p_date_debut is null or p_date_fin is null
    or p_premiere_echeance is null or p_date_fin < p_date_debut
    or p_loyer_mensuel is null or p_loyer_mensuel <= 0
    or p_montant_caution is null or p_montant_caution < 0
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE',
      'ANNUELLE','PERSONNALISEE','TOTALITE'
    ) then
    raise exception using errcode = '22023', message = 'Informations du contrat invalides.';
  end if;
  p_date_fin := app_private.date_au_jour_ancre(p_date_debut, p_date_fin);
  if p_frequence = 'TOTALITE' then
    p_premiere_echeance := p_date_fin;
  else
    p_premiere_echeance := app_private.date_au_jour_ancre(
      p_date_debut,
      p_premiere_echeance
    );
    if p_premiere_echeance < p_date_debut
      or p_premiere_echeance >= p_date_fin then
      raise exception using errcode = '22023', message = 'Première échéance invalide.';
    end if;
  end if;
  v_months := app_private.mois_duree_contrat(p_date_debut, p_date_fin);
  v_intervalle := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'PERSONNALISEE' then v_intervalle_config
    when 'TOTALITE' then v_months else 1
  end;
  update public.immobilier_contrats set
    date_debut = p_date_debut, date_fin = p_date_fin,
    premiere_echeance = p_premiere_echeance,
    loyer_mensuel = p_loyer_mensuel, montant_caution = p_montant_caution,
    frequence = p_frequence, index_eau = p_index_eau,
    index_electricite = p_index_electricite,
    confirme_par_proprietaire = false, confirme_le = null, confirme_par = null,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;

  delete from public.immobilier_notifications n
  where n.type_cible = 'ECHEANCE' and exists (
    select 1 from public.immobilier_echeances e
    where e.id = n.cible_id and e.contrat_id = p_contrat_id
      and not exists (select 1 from public.immobilier_paiements p
        where p.echeance_id = e.id)
  );
  delete from public.immobilier_echeances e
  where e.contrat_id = p_contrat_id
    and not exists (select 1 from public.immobilier_paiements p
      where p.echeance_id = e.id);
  if p_frequence = 'TOTALITE' then
    insert into public.immobilier_echeances (
      proprietaire_id, locataire_id, logement_id, contrat_id, periode_debut,
      periode_fin, date_limite, montant_attendu
    ) select c.proprietaire_id, c.locataire_id, c.logement_id, c.id,
      c.date_debut, c.date_fin, c.date_fin, c.loyer_mensuel * v_months
    from public.immobilier_contrats c where c.id = p_contrat_id
    on conflict (contrat_id, periode_debut) do nothing;
  else
    insert into public.immobilier_echeances (
      proprietaire_id, locataire_id, logement_id, contrat_id, periode_debut,
      periode_fin, date_limite, montant_attendu
    )
    select c.proprietaire_id, c.locataire_id, c.logement_id, c.id,
      s.periode::date,
      (s.periode::date + make_interval(months => v_intervalle) - interval '1 day')::date,
      s.periode::date, c.loyer_mensuel * v_intervalle
    from public.immobilier_contrats c
    cross join lateral generate_series(
      c.premiere_echeance::timestamp, (c.date_fin - 1)::timestamp,
      make_interval(months => v_intervalle)
    ) s(periode)
    where c.id = p_contrat_id
    on conflict (contrat_id, periode_debut) do nothing;
  end if;
end
$function$;

-- A contract may end on the same calendar day one year after it began.
-- This is exactly twelve months and is required when anchoring both boundary
-- dates to the contract's day of month (for example 19/10 to 19/10).
create or replace function app_private.valider_regles_contrat_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_contrat public.immobilier_contrats%rowtype;
  v_mois integer;
  v_intervalle integer;
  v_loyer_verse bigint;
begin
  select c.* into v_contrat from public.immobilier_contrats c where c.id = new.id;
  if not found then return null; end if;
  if v_contrat.date_fin >
    (v_contrat.date_debut + interval '1 year')::date then
    raise exception using errcode = '22023',
      message = 'La durée du contrat ne peut pas dépasser 12 mois.';
  end if;
  v_mois := app_private.mois_duree_contrat(
    v_contrat.date_debut, v_contrat.date_fin
  );
  v_intervalle := case v_contrat.frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_mois when 'MENSUELLE' then 1 else 0
  end;
  if v_intervalle = 0 or v_intervalle > v_mois then
    raise exception using errcode = '22023',
      message = 'La séquence choisie ne tient pas dans la durée du contrat.';
  end if;
  v_loyer_verse := v_contrat.versement_initial_annonce
    - case when v_contrat.contrat_precedent_id is null
      then v_contrat.montant_caution else 0 end;
  if v_loyer_verse < v_contrat.loyer_mensuel * v_intervalle then
    raise exception using errcode = '22023',
      message = 'Le versement initial doit couvrir la caution et au moins une séquence complète.';
  end if;
  if v_loyer_verse > v_contrat.loyer_mensuel * v_mois then
    raise exception using errcode = '22023',
      message = 'Après déduction de la caution, le versement dépasse le loyer total du contrat.';
  end if;
  return null;
end
$function$;

-- Reapply the anchored schedule to existing installment rows. The trigger
-- keeps linked invoices in sync with their source installment.
update public.immobilier_contrats c
set date_fin = app_private.date_au_jour_ancre(c.date_debut, c.date_fin),
    premiere_echeance = case
      when c.frequence = 'TOTALITE'
        then app_private.date_au_jour_ancre(c.date_debut, c.date_fin)
      else app_private.date_au_jour_ancre(c.date_debut, c.premiere_echeance)
    end,
    updated_at = now()
where c.date_debut is not null and c.date_fin is not null
  and c.date_fin >= c.date_debut
  and (
    c.date_fin is distinct from app_private.date_au_jour_ancre(c.date_debut, c.date_fin)
    or c.premiere_echeance is distinct from case
      when c.frequence = 'TOTALITE'
        then app_private.date_au_jour_ancre(c.date_debut, c.date_fin)
      else app_private.date_au_jour_ancre(c.date_debut, c.premiere_echeance)
    end
  );

-- A single-payment contract also has one canonical due row at contract end.
update public.immobilier_echeances e
set periode_debut = c.date_debut,
    periode_fin = c.date_fin,
    date_limite = c.date_fin,
    montant_attendu = c.loyer_mensuel
      * app_private.mois_duree_contrat(c.date_debut, c.date_fin)
from public.immobilier_contrats c
where c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
  and c.frequence = 'TOTALITE';

with echeances_ordonnees as (
  select e.id, c.date_debut, c.premiere_echeance,
    case c.frequence
      when 'BIMENSUELLE' then 2
      when 'TRIMESTRIELLE' then 3
      when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12
      when 'PERSONNALISEE' then greatest(coalesce(c.intervalle_mois, 1), 1)
      else 1
    end as intervalle,
    row_number() over (
      partition by c.id order by e.date_limite, e.periode_debut, e.id
    ) - 1 as rang
  from public.immobilier_echeances e
  join public.immobilier_contrats c
    on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
  where c.frequence <> 'TOTALITE' and c.premiere_echeance is not null
), dates_ancrees as (
  select id,
    app_private.date_au_jour_ancre(
      date_debut,
      (date_trunc('month', premiere_echeance::timestamp)
        + make_interval(months => (rang * intervalle)::integer))::date
    ) as date_attendue
  from echeances_ordonnees
)
update public.immobilier_echeances e
set date_limite = d.date_attendue
from dates_ancrees d
where e.id = d.id;

notify pgrst, 'reload schema';
