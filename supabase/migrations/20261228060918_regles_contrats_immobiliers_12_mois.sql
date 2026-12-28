alter function public.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text
) set schema app_private;
alter function app_private.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text
) rename to creer_contrat_initial_immobilier_legacy;
revoke all on function app_private.creer_contrat_initial_immobilier_legacy(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text
) from public, anon, authenticated;

alter function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric,
  numeric
) set schema app_private;
alter function app_private.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric,
  numeric
) rename to prolonger_contrat_immobilier_legacy;
revoke all on function app_private.prolonger_contrat_immobilier_legacy(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric,
  numeric
) from public, anon, authenticated;

create or replace function app_private.valider_regles_contrat_immobilier()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_contrat public.immobilier_contrats%rowtype;
  v_mois integer;
  v_intervalle integer;
  v_loyer_verse bigint;
begin
  select c.* into v_contrat
  from public.immobilier_contrats c
  where c.id = new.id;
  if not found then
    return null;
  end if;

  if v_contrat.date_fin >
    (v_contrat.date_debut + interval '1 year' - interval '1 day')::date then
    raise exception using errcode = '22023',
      message = 'La durée du contrat ne peut pas dépasser 12 mois.';
  end if;

  v_mois := greatest(
    extract(year from age(v_contrat.date_fin + 1, v_contrat.date_debut))::integer * 12
    + extract(month from age(v_contrat.date_fin + 1, v_contrat.date_debut))::integer
    + case when extract(day from age(v_contrat.date_fin + 1, v_contrat.date_debut)) > 0
      then 1 else 0 end,
    1
  );
  v_intervalle := case v_contrat.frequence
    when 'BIMENSUELLE' then 2
    when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6
    when 'ANNUELLE' then 12
    when 'TOTALITE' then v_mois
    when 'MENSUELLE' then 1
    else 0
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

drop trigger if exists immobilier_contrat_regles_differees
  on public.immobilier_contrats;
create constraint trigger immobilier_contrat_regles_differees
after insert or update of
  contrat_precedent_id,
  date_debut,
  date_fin,
  loyer_mensuel,
  montant_caution,
  frequence,
  versement_initial_annonce
on public.immobilier_contrats
deferrable initially deferred
for each row
execute function app_private.valider_regles_contrat_immobilier();

create or replace function public.creer_contrat_initial_immobilier(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_versement_confirme boolean,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_document_path text,
  p_justificatif_path text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_contrat uuid;
begin
  v_contrat := app_private.creer_contrat_initial_immobilier_legacy(
    p_proprietaire_id,
    p_locataire_id,
    p_date_debut,
    p_date_fin,
    p_premiere_echeance,
    p_loyer_mensuel,
    p_montant_caution,
    p_frequence,
    p_montant_verse,
    p_versement_confirme,
    p_date_versement,
    p_mode_paiement,
    p_reference_versement,
    p_index_eau,
    p_index_electricite,
    p_document_path
  );
  if nullif(btrim(p_justificatif_path), '') is not null then
    if split_part(p_justificatif_path, '/', 1) <> p_proprietaire_id::text then
      raise exception using errcode = '42501',
        message = 'Preuve de paiement invalide.';
    end if;
    update public.immobilier_paiements p
    set justificatif_path = btrim(p_justificatif_path)
    where p.proprietaire_id = p_proprietaire_id
      and p.locataire_id = p_locataire_id
      and p.date_paiement = p_date_versement
      and p.reference_transaction is not distinct from p_reference_versement
      and (
        p.echeance_id in (
          select e.id from public.immobilier_echeances e
          where e.contrat_id = v_contrat
            and e.proprietaire_id = p_proprietaire_id
        )
        or (
          p.nature = 'CAUTION'
          and p.echeance_id is null
          and p.montant = p_montant_caution
        )
      );
  end if;
  return v_contrat;
end
$function$;
revoke all on function public.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text, text
) from public, anon;
grant execute on function public.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text, text
) to authenticated;

create or replace function public.prolonger_contrat_immobilier(
  p_contrat_precedent_id uuid,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_document_path text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_justificatif_path text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_contrat uuid;
  v_proprietaire uuid;
begin
  v_contrat := app_private.prolonger_contrat_immobilier_legacy(
    p_contrat_precedent_id,
    p_date_fin,
    p_premiere_echeance,
    p_loyer_mensuel,
    p_frequence,
    p_montant_verse,
    p_date_versement,
    p_mode_paiement,
    p_reference_versement,
    p_document_path,
    p_index_eau,
    p_index_electricite
  );
  if nullif(btrim(p_justificatif_path), '') is not null then
    select c.proprietaire_id into v_proprietaire
    from public.immobilier_contrats c where c.id = v_contrat;
    if split_part(p_justificatif_path, '/', 1) <> v_proprietaire::text then
      raise exception using errcode = '42501',
        message = 'Preuve de paiement invalide.';
    end if;
    update public.immobilier_paiements p
    set justificatif_path = btrim(p_justificatif_path)
    from public.immobilier_echeances e
    where e.id = p.echeance_id
      and e.contrat_id = v_contrat
      and p.proprietaire_id = v_proprietaire
      and p.locataire_id = (
        select c.locataire_id from public.immobilier_contrats c
        where c.id = v_contrat
      )
      and p.date_paiement = p_date_versement
      and p.reference_transaction is not distinct from p_reference_versement;
  end if;
  return v_contrat;
end
$function$;
revoke all on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric,
  numeric, text
) from public, anon;
grant execute on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric,
  numeric, text
) to authenticated;

create or replace function public.supprimer_locataire_immobilier(
  p_locataire_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_date_sortie date;
  v_contrat_historique boolean;
  v_contrat_en_cours boolean;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Archivage du locataire refusé.';
  end if;
  select l.proprietaire_id, l.date_sortie
  into v_owner, v_date_sortie
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501',
      message = 'Locataire inaccessible.';
  end if;

  select exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id
  ) into v_contrat_historique;
  select exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id
      and c.proprietaire_id = v_owner
      and c.archive is false
      and c.statut = 'ACTIF'
      and c.date_fin >= v_today
  ) into v_contrat_en_cours;

  if v_role = 'GESTIONNAIRE' and v_contrat_historique then
    raise exception using errcode = '42501',
      message = 'Un gestionnaire ne peut pas archiver un locataire ayant déjà eu un contrat.';
  end if;
  if v_role = 'PROPRIETAIRE'
    and v_date_sortie is null
    and v_contrat_en_cours then
    raise exception using errcode = '42501',
      message = 'Libérez ou clôturez le contrat avant d’archiver le locataire.';
  end if;

  update public.immobilier_locataires set
    archive = true,
    date_sortie = coalesce(date_sortie, v_today),
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_locataire_immobilier(uuid)
  from public, anon;
grant execute on function public.supprimer_locataire_immobilier(uuid)
  to authenticated;
