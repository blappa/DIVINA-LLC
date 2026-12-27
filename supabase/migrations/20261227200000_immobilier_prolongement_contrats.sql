alter table public.immobilier_locataires
  add column if not exists cree_par uuid
    references public.employes(id) on delete set null,
  add column if not exists numero_carte_identite text,
  add column if not exists date_delivrance_carte date,
  add column if not exists lieu_delivrance_carte text,
  add column if not exists lieu_travail text,
  add column if not exists fonction text;

create or replace function public.creer_locataire_avec_contrat_immobilier(
  p_proprietaire_id uuid,
  p_logement_id uuid,
  p_prenom text,
  p_nom text,
  p_telephone text,
  p_whatsapp text,
  p_email text,
  p_montant_caution bigint,
  p_date_entree date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_versement_confirme boolean,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_numero_carte_identite text,
  p_date_delivrance_carte date,
  p_lieu_delivrance_carte text,
  p_lieu_travail text,
  p_fonction text
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_tenant uuid;
  v_contract uuid;
  v_rest bigint;
  v_part bigint;
  v_total bigint;
  v_due record;
begin
  if auth.uid() is null or v_owner is null
    or v_role not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  if p_logement_id is null or nullif(btrim(p_prenom), '') is null
    or nullif(btrim(p_nom), '') is null or p_date_entree is null
    or p_montant_caution is null or p_montant_caution < 0
    or p_montant_verse is null or p_montant_verse < p_montant_caution
    or nullif(btrim(p_numero_carte_identite), '') is null
    or p_date_delivrance_carte is null
    or nullif(btrim(p_lieu_delivrance_carte), '') is null then
    raise exception using errcode = '22023',
      message = 'Renseignez l’identité, la carte, le contrat et un versement au moins égal à la caution.';
  end if;
  perform 1 from public.immobilier_logements g
  where g.id = p_logement_id and g.proprietaire_id = v_owner
    and g.archive is false and g.statut = 'DISPONIBLE'
  for update;
  if not found then
    raise exception using errcode = '23503',
      message = 'Choisissez un logement disponible.';
  end if;
  if exists (
    select 1 from public.immobilier_locataires l
    where l.proprietaire_id = v_owner and l.logement_id = p_logement_id
      and l.archive is false and l.date_sortie is null
  ) then
    raise exception using errcode = '23505',
      message = 'Ce logement a déjà un locataire actif.';
  end if;
  insert into public.immobilier_locataires (
    proprietaire_id, logement_id, prenom, nom, telephone, whatsapp, email,
    montant_caution, date_entree, cree_par, numero_carte_identite,
    date_delivrance_carte, lieu_delivrance_carte, lieu_travail, fonction
  ) values (
    v_owner, p_logement_id, btrim(p_prenom), btrim(p_nom),
    coalesce(btrim(p_telephone), ''), coalesce(btrim(p_whatsapp), ''),
    coalesce(btrim(p_email), ''), p_montant_caution, p_date_entree, v_employee,
    btrim(p_numero_carte_identite), p_date_delivrance_carte,
    btrim(p_lieu_delivrance_carte), nullif(btrim(p_lieu_travail), ''),
    nullif(btrim(p_fonction), '')
  ) returning id into v_tenant;

  v_contract := public.creer_contrat_immobilier_avec_versement(
    v_owner, v_tenant, p_logement_id, p_date_entree, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    0, p_date_versement, p_mode_paiement, p_reference_versement,
    p_index_eau, p_index_electricite, false
  );
  update public.immobilier_contrats set
    versement_initial_annonce = p_montant_verse,
    date_versement_initial = p_date_versement,
    versement_initial_confirme = coalesce(p_versement_confirme, false)
  where id = v_contract;

  if coalesce(p_versement_confirme, false) and p_montant_verse > 0 then
    select coalesce(sum(e.montant_attendu), 0)::bigint into v_total
    from public.immobilier_echeances e where e.contrat_id = v_contract;
    if p_montant_verse > v_total then
      raise exception using errcode = '22023',
        message = 'Le versement dépasse le montant total prévu par le contrat.';
    end if;
    v_rest := p_montant_verse;
    for v_due in
      select e.id, e.montant_attendu from public.immobilier_echeances e
      where e.contrat_id = v_contract order by e.date_limite
    loop
      exit when v_rest <= 0;
      v_part := least(v_rest, v_due.montant_attendu);
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(),
        p_proprietaire_id := v_owner,
        p_locataire_id := v_tenant,
        p_logement_id := p_logement_id,
        p_echeance_id := v_due.id,
        p_facture_id := null,
        p_nature := 'LOYER',
        p_sens := 'ENTREE',
        p_montant := v_part,
        p_date_paiement := p_date_versement,
        p_periode_debut := null,
        p_periode_fin := null,
        p_mode_paiement := p_mode_paiement,
        p_reference_transaction := p_reference_versement,
        p_justificatif_path := null,
        p_observations := 'Versement initial du contrat',
        p_remboursement_de := null
      );
      v_rest := v_rest - v_part;
    end loop;
  end if;
  update public.immobilier_logements
  set statut = 'OCCUPE', updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  return v_tenant;
end
$function$;
revoke all on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric,
  text, date, text, text, text
) from public, anon;
grant execute on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric,
  text, date, text, text, text
) to authenticated;

create function public.prolonger_contrat_immobilier(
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
  p_index_electricite numeric
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid := public.current_employe_id();
  v_previous public.immobilier_contrats%rowtype;
  v_new_contract uuid;
  v_start date;
  v_interval integer;
  v_months integer;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Prolongement non autorisé.';
  end if;
  select c.* into v_previous
  from public.immobilier_contrats c
  where c.id = p_contrat_precedent_id and c.archive is false
  for update;
  if not found or not app_private.immobilier_autorise_proprietaire(v_previous.proprietaire_id) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if nullif(btrim(p_document_path), '') is null or p_date_fin is null
    or p_loyer_mensuel is null or p_loyer_mensuel <= 0
    or p_montant_verse is null or p_date_versement is null
    or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Le nouveau contrat signé et les informations de prolongement sont obligatoires.';
  end if;
  if exists (
    select 1 from public.immobilier_contrats c
    where c.contrat_precedent_id = v_previous.id and c.archive is false
  ) then
    raise exception using errcode = '23505', message = 'Ce contrat a déjà été prolongé.';
  end if;
  v_start := v_previous.date_fin + 1;
  v_months := greatest(
    extract(year from age(p_date_fin + 1, v_start))::integer * 12
    + extract(month from age(p_date_fin + 1, v_start))::integer
    + case when extract(day from age(p_date_fin + 1, v_start)) > 0 then 1 else 0 end,
    1
  );
  v_interval := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_months else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    ) or p_date_fin < v_start
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < v_start or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin)
    or (p_frequence <> 'TOTALITE' and v_interval > v_months)
    or p_montant_verse < p_loyer_mensuel * v_interval then
    raise exception using errcode = '22023',
      message = 'Le versement doit couvrir au moins une séquence complète du nouveau contrat.';
  end if;
  v_new_contract := public.creer_contrat_immobilier_avec_versement(
    v_previous.proprietaire_id, v_previous.locataire_id, v_previous.logement_id,
    v_start, p_date_fin, p_premiere_echeance, p_loyer_mensuel,
    v_previous.montant_caution, p_frequence, p_montant_verse,
    p_date_versement, p_mode_paiement, p_reference_versement,
    p_index_eau, p_index_electricite, true
  );
  update public.immobilier_contrats
  set contrat_precedent_id = v_previous.id,
      document_path = btrim(p_document_path),
      updated_at = now()
  where id = v_new_contract;
  update public.immobilier_contrats
  set statut = 'RENOUVELE', updated_at = now()
  where id = v_previous.id;
  return v_new_contract;
end
$function$;
revoke all on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric, numeric
) from public, anon;
grant execute on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric, numeric
) to authenticated;

create or replace function app_private.generer_notifications_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_rows integer := 0;
begin
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select c.proprietaire_id,
    case
      when c.date_fin = v_today then 'CONTRAT_EXPIRATION_JOUR'
      when c.date_fin < v_today then 'CONTRAT_EXPIRE_7J'
      when c.date_fin = v_today + 7 then 'CONTRAT_EXPIRATION_7J'
      else 'CONTRAT_EXPIRATION_15J'
    end,
    'CONTRAT', c.id,
    case when c.date_fin < v_today then v_today else c.date_fin end,
    case
      when c.date_fin = v_today then 'Contrat arrivant a expiration aujourd''hui'
      when c.date_fin < v_today then 'Contrat expire: suivi hebdomadaire'
      when c.date_fin = v_today + 7 then 'Contrat a renouveler dans 7 jours'
      else 'Contrat a renouveler dans 15 jours'
    end,
    case
      when c.date_fin < v_today then format(
        'Le contrat de %s %s est expire depuis le %s. Pensez a le renouveler ou a organiser la sortie.',
        l.prenom, l.nom, c.date_fin
      )
      when c.date_fin = v_today then format(
        'Le contrat de %s %s arrive a expiration aujourd''hui (%s). Ouvrez son profil pour le renouveler.',
        l.prenom, l.nom, c.date_fin
      )
      else format(
        'Le contrat de %s %s arrive a expiration le %s. Ouvrez son profil pour le renouveler.',
        l.prenom, l.nom, c.date_fin
      )
    end
  from public.immobilier_contrats c
  join public.immobilier_locataires l
    on l.id = c.locataire_id and l.proprietaire_id = c.proprietaire_id
    and l.archive is false
  join public.immobilier_logements g
    on g.id = c.logement_id and g.proprietaire_id = c.proprietaire_id
    and g.archive is false
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = c.proprietaire_id and a.actif is true
  where (p_proprietaire_id is null or c.proprietaire_id = p_proprietaire_id)
    and c.statut = 'ACTIF' and c.archive is false
    and (
      c.date_fin in (v_today, v_today + 7, v_today + 15)
      or (c.date_fin < v_today and mod(v_today - c.date_fin, 7) = 0)
    )
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
    do nothing;
  get diagnostics v_rows = row_count;
  return v_rows;
end
$function$;
revoke all on function app_private.generer_notifications_immobilier(uuid)
  from public, anon, authenticated;

do $cron$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job
    where jobname = 'immobilier-alertes-quotidiennes';
    perform cron.schedule(
      'immobilier-alertes-quotidiennes', '10 0 * * *',
      'select app_private.generer_notifications_immobilier(null)'
    );
  end if;
end
$cron$;

create or replace function public.supprimer_document_immobilier_locataire(
  p_document_id uuid
)
returns text
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_path text;
begin
  select d.proprietaire_id, d.document_path into v_owner, v_path
  from public.immobilier_documents_locataires d
  where d.id = p_document_id for update;
  if not found or coalesce(v_role, '') <> 'PROPRIETAIRE'
    or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501',
      message = 'Suppression reservee au proprietaire du dossier.';
  end if;
  delete from public.immobilier_documents_locataires where id = p_document_id;
  return v_path;
end
$function$;
revoke all on function public.supprimer_document_immobilier_locataire(uuid)
  from public, anon;
grant execute on function public.supprimer_document_immobilier_locataire(uuid)
  to authenticated;

create or replace function public.retirer_document_contrat_immobilier(
  p_contrat_id uuid
)
returns text
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_created_at timestamptz;
  v_path text;
begin
  select c.proprietaire_id, c.created_at, c.document_path
    into v_owner, v_created_at, v_path
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
  for update;
  if not found or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501',
      message = 'Retrait reserve au proprietaire ou a l administrateur.';
  end if;
  if v_role = 'PROPRIETAIRE'
    and now() > v_created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Le contrat est verrouille apres 24 heures.';
  end if;
  if v_path is null then return null; end if;
  update public.immobilier_contrats
  set document_path = null, updated_at = now()
  where id = p_contrat_id;
  return v_path;
end
$function$;
revoke all on function public.retirer_document_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.retirer_document_contrat_immobilier(uuid)
  to authenticated;
