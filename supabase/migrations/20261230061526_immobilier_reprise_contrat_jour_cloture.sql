-- Allow the approved same-day handover; overlap and deposit-refund checks remain enforced.
create or replace function public.creer_nouveau_contrat_immobilier(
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
  p_logement_reprise uuid,
  p_justificatif_path text default null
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
  perform 1 from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = v_owner
    and l.archive is false and l.date_sortie is not null
    and p_date_debut >= l.date_sortie for update;
  if not found then raise exception using errcode = '22023',
    message = 'Le nouveau contrat doit commencer à compter de la clôture du profil.'; end if;
  if exists (select 1 from public.immobilier_v_factures f
    where f.proprietaire_id = v_owner and f.locataire_id = p_locataire_id
      and f.archive is false and f.montant_restant > 0) then
    raise exception using errcode = '22023', message = 'Réglez les factures ouvertes avant de créer le contrat.';
  end if;
  perform 1 from public.immobilier_logements u where u.id = p_logement_reprise
    and u.proprietaire_id = v_owner and u.archive is false and u.statut = 'DISPONIBLE' for update;
  if not found or exists (select 1 from public.immobilier_locataires l
    where l.logement_id = p_logement_reprise and l.archive is false and l.date_sortie is null) then
    raise exception using errcode = '22023', message = 'Le logement choisi n’est plus disponible.';
  end if;
  if p_justificatif_path is not null and split_part(p_justificatif_path,'/',1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Preuve de paiement invalide.';
  end if;
  v_logement := p_logement_reprise;
  update public.immobilier_locataires set logement_id = v_logement, date_sortie = null,
    statut_profil = 'ACTIF', updated_at = now() where id = p_locataire_id and proprietaire_id = v_owner;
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
        p_justificatif_path := p_justificatif_path,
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
        p_justificatif_path := p_justificatif_path,
        p_observations := 'Versement initial du contrat',
        p_remboursement_de := null
      );
      v_rest := v_rest - v_part;
    end loop;
  end if;
  update public.immobilier_logements set
    statut = 'OCCUPE',
    updated_at = now()
  where id = v_logement and proprietaire_id = v_owner;
  return v_contract;
end
$function$;
notify pgrst, 'reload schema';
