create or replace function public.creer_locataire_immobilier(
  p_proprietaire_id uuid,
  p_logement_id uuid,
  p_prenom text,
  p_nom text,
  p_telephone text,
  p_whatsapp text,
  p_email text,
  p_numero_carte_identite text,
  p_date_delivrance_carte date,
  p_lieu_delivrance_carte text,
  p_lieu_travail text,
  p_fonction text,
  p_date_entree date
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_tenant uuid;
begin
  if auth.uid() is null or v_owner is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  if p_logement_id is null or nullif(btrim(p_prenom), '') is null
    or nullif(btrim(p_nom), '') is null
    or nullif(btrim(p_numero_carte_identite), '') is null
    or p_date_delivrance_carte is null
    or nullif(btrim(p_lieu_delivrance_carte), '') is null
    or p_date_entree is null then
    raise exception using errcode = '22023',
      message = 'Renseignez le logement, le nom et les informations obligatoires de la carte d’identité.';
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
    select 1 from public.immobilier_contrats c
    where c.proprietaire_id = v_owner and c.logement_id = p_logement_id
      and c.archive is false and c.statut = 'ACTIF'
      and c.date_fin >= (now() at time zone 'Africa/Douala')::date
  ) then
    raise exception using errcode = '23505',
      message = 'Ce logement possède déjà un contrat en cours.';
  end if;
  insert into public.immobilier_locataires (
    proprietaire_id, logement_id, prenom, nom, telephone, whatsapp, email,
    montant_caution, date_entree, date_sortie, archive, cree_par,
    numero_carte_identite, date_delivrance_carte, lieu_delivrance_carte,
    lieu_travail, fonction
  ) values (
    v_owner, p_logement_id, btrim(p_prenom), btrim(p_nom),
    coalesce(btrim(p_telephone), ''), coalesce(btrim(p_whatsapp), ''),
    coalesce(btrim(p_email), ''), 0, p_date_entree, null, false, v_employee,
    btrim(p_numero_carte_identite), p_date_delivrance_carte,
    btrim(p_lieu_delivrance_carte), nullif(btrim(p_lieu_travail), ''),
    nullif(btrim(p_fonction), '')
  ) returning id into v_tenant;
  update public.immobilier_logements
  set statut = 'OCCUPE', updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  return v_tenant;
end
$function$;
revoke all on function public.creer_locataire_immobilier(
  uuid, uuid, text, text, text, text, text, text, date, text, text, text, date
) from public, anon;
grant execute on function public.creer_locataire_immobilier(
  uuid, uuid, text, text, text, text, text, text, date, text, text, text, date
) to authenticated;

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
  p_document_path text
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_logement uuid;
  v_contract uuid;
  v_interval integer;
  v_months integer;
  v_total_loyer bigint;
  v_sequence bigint;
  v_loyer_verse bigint;
  v_rest bigint;
  v_part bigint;
  v_due record;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or v_owner is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  select l.logement_id into v_logement
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = v_owner
    and l.archive is false and l.date_sortie is null
  for update;
  if not found then
    raise exception using errcode = '23503',
      message = 'Locataire actif introuvable.';
  end if;
  if exists (
    select 1 from public.immobilier_contrats c
    where c.proprietaire_id = v_owner and c.locataire_id = p_locataire_id
      and c.archive is false
  ) then
    raise exception using errcode = '23505',
      message = 'Ce locataire a déjà un contrat; utilisez le renouvellement après son expiration.';
  end if;
  if nullif(btrim(p_document_path), '') is null
    or split_part(p_document_path, '/', 1) <> v_owner::text
    or p_date_debut is null or p_date_fin is null
    or p_date_fin < p_date_debut or p_premiere_echeance is null
    or p_date_versement is null or p_loyer_mensuel is null
    or p_loyer_mensuel <= 0 or p_montant_caution is null
    or p_montant_caution < 0 or p_montant_verse is null
    or p_montant_verse < p_montant_caution
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Document signé, dates et montants du contrat obligatoires.';
  end if;
  v_months := greatest(
    extract(year from age(p_date_fin + 1, p_date_debut))::integer * 12
    + extract(month from age(p_date_fin + 1, p_date_debut))::integer
    + case when extract(day from age(p_date_fin + 1, p_date_debut)) > 0
      then 1 else 0 end,
    1
  );
  v_interval := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_months else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    ) or (p_frequence <> 'TOTALITE' and v_interval > v_months)
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < p_date_debut or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin) then
    raise exception using errcode = '22023',
      message = 'Dates ou séquence du contrat invalides.';
  end if;

  v_contract := public.creer_contrat_immobilier_avec_versement(
    v_owner, p_locataire_id, v_logement, p_date_debut, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    0, p_date_versement, p_mode_paiement, p_reference_versement,
    p_index_eau, p_index_electricite, false
  );
  select coalesce(sum(e.montant_attendu), 0)::bigint,
    coalesce((array_agg(e.montant_attendu order by e.date_limite))[1], 0)::bigint
  into v_total_loyer, v_sequence
  from public.immobilier_echeances e where e.contrat_id = v_contract;
  v_loyer_verse := p_montant_verse - p_montant_caution;
  if v_loyer_verse < v_sequence then
    raise exception using errcode = '22023',
      message = 'Le versement doit couvrir la caution et au moins une séquence du contrat.';
  end if;
  if v_loyer_verse > v_total_loyer then
    raise exception using errcode = '22023',
      message = 'Après déduction de la caution, le versement dépasse le loyer total prévu au contrat.';
  end if;

  update public.immobilier_contrats set
    document_path = btrim(p_document_path),
    versement_initial_annonce = p_montant_verse,
    date_versement_initial = p_date_versement,
    versement_initial_confirme = coalesce(p_versement_confirme, false),
    updated_at = now()
  where id = v_contract and proprietaire_id = v_owner;
  update public.immobilier_locataires set
    date_entree = p_date_debut,
    date_sortie = case when p_date_fin < v_today then p_date_fin else null end,
    montant_caution = p_montant_caution,
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;

  if coalesce(p_versement_confirme, false) then
    if p_montant_caution > 0 then
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(),
        p_proprietaire_id := v_owner,
        p_locataire_id := p_locataire_id,
        p_logement_id := v_logement,
        p_echeance_id := null,
        p_facture_id := null,
        p_nature := 'CAUTION',
        p_sens := 'ENTREE',
        p_montant := p_montant_caution,
        p_date_paiement := p_date_versement,
        p_periode_debut := null,
        p_periode_fin := null,
        p_mode_paiement := p_mode_paiement,
        p_reference_transaction := p_reference_versement,
        p_justificatif_path := null,
        p_observations := 'Caution remboursable du contrat',
        p_remboursement_de := null
      );
    end if;
    v_rest := v_loyer_verse;
    for v_due in
      select e.id, e.montant_attendu from public.immobilier_echeances e
      where e.contrat_id = v_contract order by e.date_limite
    loop
      exit when v_rest <= 0;
      v_part := least(v_rest, v_due.montant_attendu);
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(),
        p_proprietaire_id := v_owner,
        p_locataire_id := p_locataire_id,
        p_logement_id := v_logement,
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
  update public.immobilier_logements set
    statut = case when p_date_debut <= v_today and p_date_fin >= v_today
      then 'OCCUPE' else 'DISPONIBLE' end,
    updated_at = now()
  where id = v_logement and proprietaire_id = v_owner;
  return v_contract;
end
$function$;
revoke all on function public.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text
) from public, anon;
grant execute on function public.creer_contrat_initial_immobilier(
  uuid, uuid, date, date, date, bigint, bigint, text, bigint, boolean, date,
  text, text, numeric, numeric, text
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
  p_index_electricite numeric
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_previous public.immobilier_contrats%rowtype;
  v_new_contract uuid;
  v_start date;
  v_interval integer;
  v_months integer;
  v_today date := (now() at time zone 'Africa/Douala')::date;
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
  if v_previous.date_fin >= v_today then
    raise exception using errcode = '22023',
      message = 'Le renouvellement est disponible après l’expiration du contrat.';
  end if;
  if nullif(btrim(p_document_path), '') is null
    or split_part(p_document_path, '/', 1) <> v_previous.proprietaire_id::text
    or p_date_fin is null or p_loyer_mensuel is null
    or p_loyer_mensuel <= 0 or p_montant_verse is null
    or p_date_versement is null or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Le contrat signé et les informations de renouvellement sont obligatoires.';
  end if;
  if exists (
    select 1 from public.immobilier_contrats c
    where c.contrat_precedent_id = v_previous.id and c.archive is false
  ) then
    raise exception using errcode = '23505', message = 'Ce contrat a déjà été renouvelé.';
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
  update public.immobilier_locataires
  set date_entree = v_start, date_sortie = null,
      montant_caution = v_previous.montant_caution, updated_at = now()
  where id = v_previous.locataire_id
    and proprietaire_id = v_previous.proprietaire_id;
  update public.immobilier_logements
  set statut = case when v_start <= v_today and p_date_fin >= v_today
    then 'OCCUPE' else 'DISPONIBLE' end,
    updated_at = now()
  where id = v_previous.logement_id
    and proprietaire_id = v_previous.proprietaire_id;
  return v_new_contract;
end
$function$;
revoke all on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric, numeric
) from public, anon;
grant execute on function public.prolonger_contrat_immobilier(
  uuid, date, date, bigint, text, bigint, date, text, text, text, numeric, numeric
) to authenticated;
