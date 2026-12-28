create or replace function public.actions_immobilier_historique()
returns table (
  id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, statut text, motif_refus text,
  soumise_le timestamptz, traitee_le timestamptz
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
      a.titre, a.details, a.donnees, a.statut, a.motif_refus,
      a.soumise_le, a.traitee_le
    from public.immobilier_actions_gestionnaires a
    where (v_role = 'GESTIONNAIRE' and a.gestionnaire_id = v_employee)
      or (v_role = 'PROPRIETAIRE' and a.proprietaire_id = v_employee)
      or (v_role = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    order by a.soumise_le desc, a.id desc;
end
$function$;
revoke all on function public.actions_immobilier_historique()
  from public, anon, authenticated;
grant execute on function public.actions_immobilier_historique()
  to authenticated;

create table if not exists app_private.immobilier_alertes_actions (
  action_id uuid not null references public.immobilier_actions_gestionnaires(id)
    on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  created_at timestamptz not null default now(),
  lue_le timestamptz,
  primary key (action_id, employe_id)
);
alter table app_private.immobilier_alertes_actions enable row level security;
revoke all on app_private.immobilier_alertes_actions from public, anon, authenticated;

create or replace function app_private.preparer_alertes_action_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.statut = 'EN_ATTENTE_PROPRIETAIRE' then
    insert into app_private.immobilier_alertes_actions(action_id, employe_id)
    select new.id, e.id
    from public.employes e
    where e.actif is true and (
      e.id = new.proprietaire_id or e.role = 'ADMINISTRATEUR'
    )
    on conflict (action_id, employe_id) do nothing;
  end if;
  return new;
end
$function$;
revoke all on function app_private.preparer_alertes_action_immobilier()
  from public, anon, authenticated;
drop trigger if exists preparer_alertes_action_immobilier
  on public.immobilier_actions_gestionnaires;
create trigger preparer_alertes_action_immobilier
after insert on public.immobilier_actions_gestionnaires
for each row execute function app_private.preparer_alertes_action_immobilier();

insert into app_private.immobilier_alertes_actions(action_id, employe_id)
select a.id, e.id
from public.immobilier_actions_gestionnaires a
join public.employes e on e.actif is true and (
  e.id = a.proprietaire_id or e.role = 'ADMINISTRATEUR'
)
where a.statut = 'EN_ATTENTE_PROPRIETAIRE'
on conflict (action_id, employe_id) do nothing;

create or replace function app_private.notifier_groupe_action_contrat_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_groupe_id uuid;
begin
  if old.statut is distinct from 'EN_ATTENTE_PROPRIETAIRE'
    or new.statut not in ('VALIDEE','REFUSEE') then
    return new;
  end if;
  if new.statut = 'VALIDEE' then
    case new.type_action
      when 'CONTRAT_CREER' then
        update public.immobilier_contrats c set
          confirme_par_proprietaire = true,
          confirme_le = coalesce(c.confirme_le, new.traitee_le, now()),
          confirme_par = coalesce(c.confirme_par, new.traitee_par),
          updated_at = now()
        where c.id = (
          select cible.id from public.immobilier_contrats cible
          where cible.proprietaire_id = new.proprietaire_id
            and cible.locataire_id = (new.donnees->>'locataire_id')::uuid
            and cible.logement_id = (new.donnees->>'logement_id')::uuid
            and cible.date_debut = (new.donnees->>'date_debut')::date
            and cible.date_fin = (new.donnees->>'date_fin')::date
          order by cible.created_at desc limit 1
        );
      when 'CONTRAT_INITIAL' then
        update public.immobilier_contrats c set
          confirme_par_proprietaire = true,
          confirme_le = coalesce(c.confirme_le, new.traitee_le, now()),
          confirme_par = coalesce(c.confirme_par, new.traitee_par),
          updated_at = now()
        where c.id = (
          select cible.id from public.immobilier_contrats cible
          where cible.proprietaire_id = new.proprietaire_id
            and cible.locataire_id = (new.donnees->>'locataire_id')::uuid
            and cible.date_debut = (new.donnees->>'date_debut')::date
            and cible.date_fin = (new.donnees->>'date_fin')::date
          order by cible.created_at desc limit 1
        );
      when 'CONTRAT_PROLONGER' then
        update public.immobilier_contrats c set
          confirme_par_proprietaire = true,
          confirme_le = coalesce(c.confirme_le, new.traitee_le, now()),
          confirme_par = coalesce(c.confirme_par, new.traitee_par),
          updated_at = now()
        where c.id = (
          select cible.id from public.immobilier_contrats cible
          where cible.contrat_precedent_id =
            (new.donnees->>'contrat_precedent_id')::uuid
          order by cible.created_at desc limit 1
        );
      when 'CONTRAT_MODIFIER' then
        update public.immobilier_contrats c set
          confirme_par_proprietaire = true,
          confirme_le = coalesce(c.confirme_le, new.traitee_le, now()),
          confirme_par = coalesce(c.confirme_par, new.traitee_par),
          updated_at = now()
        where c.id = (new.donnees->>'contrat_id')::uuid
          and c.proprietaire_id = new.proprietaire_id;
      else
        null;
    end case;
  end if;
  select e.groupe_id into v_groupe_id
  from public.employes e where e.id = new.gestionnaire_id;
  insert into app_private.immobilier_alertes_actions(action_id, employe_id)
  select new.id, e.id
  from public.employes e
  where e.actif is true and (
    e.id in (new.proprietaire_id, new.gestionnaire_id)
    or e.role = 'ADMINISTRATEUR'
    or (v_groupe_id is not null and e.groupe_id = v_groupe_id)
  )
  on conflict (action_id, employe_id) do update
    set created_at = excluded.created_at, lue_le = null;
  return new;
end
$function$;
revoke all on function app_private.notifier_groupe_action_contrat_immobilier()
  from public, anon, authenticated;
drop trigger if exists notifier_groupe_action_contrat_immobilier
  on public.immobilier_actions_gestionnaires;
create trigger notifier_groupe_action_contrat_immobilier
after update of statut on public.immobilier_actions_gestionnaires
for each row execute function app_private.notifier_groupe_action_contrat_immobilier();

create or replace function public.notifications_actions_immobilier()
returns table (
  id uuid, action_id uuid, destinataire_id uuid, role_destinataire text,
  titre text, message text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.id, e.id, e.role,
    case when a.type_action like 'CONTRAT_%' then
        case a.statut when 'VALIDEE' then 'Contrat validé'
          else 'Contrat rejeté' end
      when a.statut = 'VALIDEE' then 'Demande immobilière validée'
      else 'Demande immobilière rejetée' end,
    a.titre || case a.statut when 'VALIDEE'
      then ' : contrat validé.'
      else ' : contrat rejeté. ' || coalesce(a.motif_refus, '') end,
    al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null
    and a.statut in ('VALIDEE','REFUSEE')
  union all
  select a.id, a.id, a.proprietaire_id, 'PROPRIETAIRE',
    'Action immobilière à valider', a.titre || ' · ' || a.details, a.soumise_le
  from public.immobilier_actions_gestionnaires a
  where public.current_employe_role() = 'PROPRIETAIRE'
    and a.proprietaire_id = public.current_employe_id()
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE' and a.notifie_le is null
  union all
  select a.id, a.id, e.id, 'ADMINISTRATEUR',
    'Action immobilière à valider', a.titre || ' · ' || a.details, al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where e.id = public.current_employe_id()
    and e.role = 'ADMINISTRATEUR'
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
    and al.lue_le is null
  order by 7 desc
$function$;
revoke all on function public.notifications_actions_immobilier()
  from public, anon, authenticated;
grant execute on function public.notifications_actions_immobilier()
  to authenticated;

create or replace function public.marquer_action_immobilier_notifiee(
  p_action_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  update app_private.immobilier_alertes_actions
  set lue_le = now()
  where action_id = p_action_id
    and employe_id = public.current_employe_id()
    and lue_le is null;
  if public.current_employe_role() = 'PROPRIETAIRE' then
    update public.immobilier_actions_gestionnaires
    set notifie_le = now()
    where id = p_action_id and proprietaire_id = public.current_employe_id()
      and statut = 'EN_ATTENTE_PROPRIETAIRE';
  end if;
end
$function$;
revoke all on function public.marquer_action_immobilier_notifiee(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_action_immobilier_notifiee(uuid)
  to authenticated;

create or replace function app_private.mois_duree_contrat(
  p_date_debut date,
  p_date_fin date
)
returns integer
language sql immutable strict set search_path = ''
as $function$
  select greatest(
    extract(year from age(p_date_fin, p_date_debut))::integer * 12
      + extract(month from age(p_date_fin, p_date_debut))::integer
      + case when extract(day from age(p_date_fin, p_date_debut)) > 0
        then 1 else 0 end,
    1
  )
$function$;
revoke all on function app_private.mois_duree_contrat(date,date)
  from public, anon, authenticated;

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
    (v_contrat.date_debut + interval '1 year' - interval '1 day')::date then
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
    new.date_limite := v_contrat.date_fin;
  end if;
  return new;
end
$function$;
revoke all on function app_private.corriger_montant_echeance_totalite()
  from public, anon, authenticated;
drop trigger if exists corriger_montant_echeance_totalite
  on public.immobilier_echeances;
create trigger corriger_montant_echeance_totalite
before insert or update of montant_attendu, periode_debut, periode_fin, date_limite
on public.immobilier_echeances
for each row execute function app_private.corriger_montant_echeance_totalite();

create or replace function app_private.verifier_contrat_sans_chevauchement()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.archive is true or new.logement_id is null
    or new.date_debut is null or new.date_fin is null then
    return new;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('immobilier/contrat/logement:' || new.logement_id::text, 0)
  );
  if exists (
    select 1 from public.immobilier_contrats c
    where c.logement_id = new.logement_id and c.archive is false
      and c.id is distinct from new.id
      and daterange(c.date_debut, c.date_fin, '[]')
        && daterange(new.date_debut, new.date_fin, '[]')
  ) then
    raise exception using errcode = '23P01',
      message = 'Un contrat existe déjà dans ce logement pour cette période.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_contrat_sans_chevauchement()
  from public, anon, authenticated;
drop trigger if exists verifier_contrat_sans_chevauchement
  on public.immobilier_contrats;
create trigger verifier_contrat_sans_chevauchement
before insert or update of logement_id, date_debut, date_fin, archive
on public.immobilier_contrats
for each row execute function app_private.verifier_contrat_sans_chevauchement();

create or replace function app_private.verrouiller_contrat_termine_ou_expire()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if (old.statut in ('TERMINE','RESILIE','RUPTURE') or old.date_fin < v_today)
    and (
      new.logement_id is distinct from old.logement_id
      or new.date_debut is distinct from old.date_debut
      or new.date_fin is distinct from old.date_fin
      or new.loyer_mensuel is distinct from old.loyer_mensuel
      or new.montant_caution is distinct from old.montant_caution
      or new.frequence is distinct from old.frequence
      or new.index_eau is distinct from old.index_eau
      or new.index_electricite is distinct from old.index_electricite
      or new.confirme_par_proprietaire is distinct from old.confirme_par_proprietaire
      or new.confirme_le is distinct from old.confirme_le
      or new.confirme_par is distinct from old.confirme_par
      or new.archive is distinct from old.archive
    ) then
    raise exception using errcode = '55000',
      message = 'Un contrat terminé, expiré ou rompu est verrouillé et ne peut plus être modifié.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verrouiller_contrat_termine_ou_expire()
  from public, anon, authenticated;
drop trigger if exists verrouiller_contrat_termine_ou_expire
  on public.immobilier_contrats;
create trigger verrouiller_contrat_termine_ou_expire
before update of logement_id, date_debut, date_fin, loyer_mensuel,
  montant_caution, frequence, index_eau, index_electricite,
  confirme_par_proprietaire, confirme_le, confirme_par, archive
on public.immobilier_contrats
for each row execute function app_private.verrouiller_contrat_termine_ou_expire();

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
      p_premiere_echeance::timestamp, p_date_fin::timestamp,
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
revoke all on function public.creer_contrat_immobilier_avec_versement(
  uuid,uuid,uuid,date,date,date,bigint,bigint,text,bigint,date,text,text,numeric,numeric,boolean
) from public, anon, authenticated;
grant execute on function public.creer_contrat_immobilier_avec_versement(
  uuid,uuid,uuid,date,date,date,bigint,bigint,text,bigint,date,text,text,numeric,numeric,boolean
) to authenticated;

create or replace function app_private.proteger_contrat_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() = 'PROPRIETAIRE'
    and old.confirme_par_proprietaire is true
    and new.confirme_par_proprietaire is true
    and (
      new.date_debut is distinct from old.date_debut
      or new.date_fin is distinct from old.date_fin
      or new.premiere_echeance is distinct from old.premiere_echeance
      or new.loyer_mensuel is distinct from old.loyer_mensuel
      or new.montant_caution is distinct from old.montant_caution
      or new.frequence is distinct from old.frequence
      or new.index_eau is distinct from old.index_eau
      or new.index_electricite is distinct from old.index_electricite
      or new.document_path is distinct from old.document_path
      or new.archive is distinct from old.archive
    ) then
    raise exception using errcode = '42501',
      message = 'Rouvrez la confirmation du contrat avant de le modifier.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_contrat_immobilier()
  from public, anon, authenticated;

create or replace function public.invalider_confirmation_contrat_immobilier(
  p_contrat_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Seul le propriÃ©taire ou l''administrateur peut rouvrir le contrat.';
  end if;
  select c.proprietaire_id into v_owner
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
    and c.confirme_par_proprietaire is true
  for update;
  if not found
    or (v_role = 'PROPRIETAIRE' and v_owner <> v_employee)
    or (v_role = 'ADMINISTRATEUR'
      and not app_private.immobilier_peut_gerer(v_owner)) then
    raise exception using errcode = '42501',
      message = 'Contrat confirmÃ© inaccessible.';
  end if;
  if exists (
    select 1 from public.immobilier_contrats c
    where c.id = p_contrat_id
      and (c.statut in ('TERMINE','RESILIE','RUPTURE')
        or c.date_fin < (now() at time zone 'Africa/Douala')::date)
  ) then
    raise exception using errcode = '55000',
      message = 'Un contrat terminÃ©, expirÃ© ou rompu ne peut plus Ãªtre rouvert.';
  end if;
  update public.immobilier_contrats set
    confirme_par_proprietaire = false,
    confirme_le = null,
    confirme_par = null,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.invalider_confirmation_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.invalider_confirmation_contrat_immobilier(uuid)
  to authenticated;

update public.immobilier_echeances e
set montant_attendu = c.loyer_mensuel * app_private.mois_duree_contrat(
      c.date_debut, c.date_fin
    )
from public.immobilier_contrats c
where c.id = e.contrat_id and c.frequence = 'TOTALITE'
  and e.montant_attendu is distinct from
    c.loyer_mensuel * app_private.mois_duree_contrat(c.date_debut, c.date_fin);

create or replace function public.traiter_action_immobilier_gestionnaire(
  p_action_id uuid,
  p_accepter boolean,
  p_motif text default null,
  p_montant_remboursement bigint default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_annonce uuid;
  v_d jsonb;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '') not in
    ('PROPRIETAIRE','ADMINISTRATEUR')
    or p_accepter is null then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire ou l’administrateur peut traiter une action du gestionnaire.';
  end if;
  select a.* into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and (
      (public.current_employe_role() = 'PROPRIETAIRE'
        and a.proprietaire_id = v_employee)
      or (public.current_employe_role() = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    )
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_action.proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Cette action n’est plus en attente ou est inaccessible.';
  end if;

  if p_accepter then
    v_d := v_action.donnees;
    case v_action.type_action
      when 'ANNONCE_CREER' then
        v_annonce := public.creer_annonce_immobilier(v_action.proprietaire_id,
          v_d->>'categorie', v_d->>'libelle', v_d->>'description', v_d->>'document_path');
        update public.immobilier_annonces set cree_par = v_action.gestionnaire_id where id = v_annonce;
      when 'IMMEUBLE_CREER' then
        insert into public.immobilier_immeubles (
          proprietaire_id, groupe_id, nom, adresse, localisation
        ) values (
          v_action.proprietaire_id, (v_d->>'groupe_id')::uuid,
          v_d->>'nom', coalesce(v_d->>'adresse',''),
          coalesce(v_d->>'localisation','')
        );
      when 'IMMEUBLE_MODIFIER' then
        perform public.modifier_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid, v_d->>'nom',
          v_d->>'adresse', v_d->>'localisation'
        );
      when 'IMMEUBLE_ARCHIVER' then
        perform public.supprimer_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid
        );
      when 'LOGEMENT_CREER' then
        insert into public.immobilier_logements (
          proprietaire_id, immeuble_id, reference, etage,
          type_logement, loyer_mensuel
        ) values (
          v_action.proprietaire_id, (v_d->>'immeuble_id')::uuid,
          v_d->>'reference', coalesce(v_d->>'etage',''),
          coalesce(v_d->>'type_logement','AUTRE'),
          coalesce((v_d->>'loyer_mensuel')::bigint,0)
        );
      when 'LOGEMENT_MODIFIER' then
        perform public.modifier_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid, v_d->>'nom', v_d->>'reference'
        );
      when 'LOGEMENT_ARCHIVER' then
        perform public.supprimer_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid
        );
      when 'LOGEMENT_STATUT' then
        perform public.changer_statut_logement_immobilier(
          (v_d->>'logement_id')::uuid, v_d->>'action',
          v_d->>'motif', nullif(v_d->>'prochaine_echeance','')::date
        );
      when 'LOCATAIRE_CREER' then
        perform public.creer_locataire_immobilier(
          v_action.proprietaire_id, (v_d->>'logement_id')::uuid,
          v_d->>'prenom', v_d->>'nom', coalesce(v_d->>'telephone',''),
          coalesce(v_d->>'whatsapp',''), coalesce(v_d->>'email',''),
          v_d->>'numero_carte_identite',
          (v_d->>'date_delivrance_carte')::date,
          v_d->>'lieu_delivrance_carte', v_d->>'lieu_travail',
          v_d->>'fonction', (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_MODIFIER' then
        perform public.modifier_locataire_immobilier(
          (v_d->>'locataire_id')::uuid, v_d->>'prenom', v_d->>'nom',
          v_d->>'telephone', v_d->>'whatsapp', v_d->>'email',
          nullif(v_d->>'montant_caution','')::bigint,
          (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_ARCHIVER' then
        perform public.supprimer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid
        );
      when 'LOCATAIRE_CLOTURER' then
        perform public.cloturer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid,
          v_d->>'type_cloture',
          coalesce(p_montant_remboursement,
            (v_d->>'montant_remboursement')::bigint)
        );
      when 'DOCUMENT_AJOUTER' then
        insert into public.immobilier_documents_locataires (
          proprietaire_id, locataire_id, categorie, titre,
          date_document, document_path, cree_par
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          v_d->>'categorie', v_d->>'titre',
          (v_d->>'date_document')::date, v_d->>'document_path', v_employee
        );
      when 'DOCUMENT_SUPPRIMER' then
        perform public.supprimer_document_immobilier_locataire(
          (v_d->>'document_id')::uuid
        );
      when 'CONTRAT_DOCUMENT_RETIRER' then
        perform public.retirer_document_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'CONTRAT_CREER' then
        insert into public.immobilier_contrats (
          proprietaire_id, locataire_id, logement_id, date_debut,
          date_fin, premiere_echeance, loyer_mensuel, montant_caution,
          frequence, index_eau, index_electricite, document_path
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          coalesce((v_d->>'montant_caution')::bigint,0),
          v_d->>'frequence', coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path'
        );
      when 'CONTRAT_INITIAL' then
        if nullif(v_d->>'logement_reprise','') is not null then
        perform public.creer_nouveau_contrat_immobilier(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'date_debut')::date, (v_d->>'date_fin')::date,
          (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          coalesce((v_d->>'versement_confirme')::boolean,false),
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path', (v_d->>'logement_reprise')::uuid, v_d->>'justificatif_path'
        );
        else
        perform public.creer_contrat_initial_immobilier(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'date_debut')::date, (v_d->>'date_fin')::date,
          (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          coalesce((v_d->>'versement_confirme')::boolean,false),
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path', v_d->>'justificatif_path'
        );
        end if;
      when 'CONTRAT_PROLONGER' then
        perform public.prolonger_contrat_immobilier(
          (v_d->>'contrat_precedent_id')::uuid,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement', v_d->>'document_path',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'justificatif_path'
        );
      when 'CONTRAT_MODIFIER' then
        perform public.modifier_contrat_immobilier(
          (v_d->>'contrat_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'index_eau')::numeric,
          (v_d->>'index_electricite')::numeric
        );
      when 'CONTRAT_ARCHIVER' then
        perform public.supprimer_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'PAIEMENT_ENREGISTRER' then
        perform public.enregistrer_paiement_immobilier(
          (v_d->>'cle_operation')::uuid, v_action.proprietaire_id,
          (v_d->>'locataire_id')::uuid, (v_d->>'logement_id')::uuid,
          nullif(v_d->>'echeance_id','')::uuid,
          nullif(v_d->>'facture_id','')::uuid,
          v_d->>'nature', v_d->>'sens', (v_d->>'montant')::bigint,
          (v_d->>'date_paiement')::date,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'mode_paiement', v_d->>'reference_transaction',
          v_d->>'justificatif_path', v_d->>'observations',
          nullif(v_d->>'remboursement_de','')::uuid
        );
      when 'FACTURE_CREER' then
        perform public.creer_facture_immobiliere_avec_encaissement(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, v_d->>'nature', v_d->>'libelle',
          (v_d->>'date_limite')::date, (v_d->>'montant')::bigint,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'document_path', v_d->>'justificatif_path',
          coalesce((v_d->>'montant_recu')::bigint,0),
          nullif(v_d->>'date_paiement','')::date,
          coalesce(v_d->>'mode_paiement','ESPECE'),
          v_d->>'observations'
        );
      when 'FACTURE_RECURRENTE_CREER' then
        perform public.creer_facture_recurrente_immobiliere(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'contrat_id')::uuid,
          v_d->>'nature', v_d->>'libelle',
          (v_d->>'premiere_occurrence')::date,
          (v_d->>'montant')::bigint, v_d->>'frequence',
          v_d->>'document_path'
        );
        perform public.generer_factures_recurrentes_immobilier(
          v_action.proprietaire_id
        );
      else
        raise exception using errcode = '22023',
          message = 'Type d’action immobilière non pris en charge.';
    end case;
    update public.immobilier_actions_gestionnaires set
      statut = 'VALIDEE', traitee_le = now(), traitee_par = v_employee
    where id = p_action_id;
  else
    update public.immobilier_actions_gestionnaires set
      statut = 'REFUSEE', traitee_le = now(), traitee_par = v_employee,
      motif_refus = nullif(btrim(p_motif), '')
    where id = p_action_id;
  end if;
end
$function$;
revoke all on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) from public, anon;
grant execute on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) to authenticated;

-- Admins receive all pending action types.
create or replace function public.actions_immobilier_en_attente()
returns table (
  id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, statut text, motif_refus text,
  soumise_le timestamptz, traitee_le timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.proprietaire_id, a.gestionnaire_id, a.type_action,
    a.titre, a.details, a.donnees, a.statut, a.motif_refus,
    a.soumise_le, a.traitee_le
  from public.immobilier_actions_gestionnaires a
  where a.statut = 'EN_ATTENTE_PROPRIETAIRE'
    and (
      (public.current_employe_role() = 'PROPRIETAIRE'
        and a.proprietaire_id = public.current_employe_id())
      or (public.current_employe_role() = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    )
  order by a.soumise_le, a.id
$function$;
revoke all on function public.actions_immobilier_en_attente()
  from public, anon;
grant execute on function public.actions_immobilier_en_attente()
  to authenticated;

notify pgrst, 'reload schema';
