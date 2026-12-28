create or replace function app_private.generer_reference_facture_immobiliere()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_logement_reference text;
  v_slug text;
  v_precedente uuid;
begin
  new.id := coalesce(new.id, gen_random_uuid());
  if nullif(btrim(new.reference), '') is null then
    select l.reference into v_logement_reference
    from public.immobilier_logements l
    where l.id = new.logement_id
      and l.proprietaire_id = new.proprietaire_id;
    v_slug := upper(regexp_replace(coalesce(v_logement_reference, ''), '[^A-Za-z0-9]', '', 'g'));
    if v_slug = '' then v_slug := 'LOG'; end if;
    new.reference := 'FIM-' || left(v_slug, 12) || '-'
      || to_char(new.date_limite, 'DDMMYYYY') || '-'
      || upper(left(replace(new.id::text, '-', ''), 8));
  end if;
  if new.facture_precedente_id is null then
    select f.id into v_precedente
    from public.immobilier_v_factures f
    where f.proprietaire_id = new.proprietaire_id
      and f.locataire_id = new.locataire_id
      and f.archive is false
      and f.montant_restant > 0
    order by f.date_limite, f.created_at
    limit 1;
    new.facture_precedente_id := v_precedente;
  end if;
  return new;
end
$function$;

create or replace function public.creer_facture_immobiliere_avec_encaissement(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_logement_id uuid,
  p_nature text,
  p_libelle text,
  p_date_limite date,
  p_montant bigint,
  p_periode_debut date,
  p_periode_fin date,
  p_document_path text,
  p_montant_recu bigint,
  p_date_paiement date,
  p_mode_paiement text,
  p_observations text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_facture uuid;
  v_facture_precedente uuid;
  v_logement uuid;
  v_montant_attendu bigint;
begin
  if auth.uid() is null
    or coalesce(public.current_employe_role(), '') not in
      ('ADMINISTRATEUR', 'PROPRIETAIRE', 'GESTIONNAIRE')
    or p_proprietaire_id is null
    or not app_private.immobilier_peut_facturer(p_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  if p_nature not in ('LOYER', 'EAU', 'ELECTRICITE', 'AUTRE_CHARGE')
    or nullif(btrim(p_libelle), '') is null
    or p_date_limite is null or p_montant is null or p_montant <= 0
    or p_montant_recu is null or p_montant_recu < 0 then
    raise exception using errcode = '22023',
      message = 'Vérifiez la nature, le libellé et les montants de la facture.';
  end if;
  if p_nature = 'LOYER' and (
    p_periode_debut is null or p_periode_fin is null
    or p_periode_fin < p_periode_debut
  ) then
    raise exception using errcode = '22023',
      message = 'La période du loyer partiel est invalide.';
  end if;
  if p_document_path is not null
    and split_part(p_document_path, '/', 1) <> p_proprietaire_id::text then
    raise exception using errcode = '42501',
      message = 'Document de facture invalide.';
  end if;

  select l.logement_id into v_logement
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = p_proprietaire_id
    and l.archive is false;
  if not found or v_logement <> p_logement_id then
    raise exception using errcode = '23503',
      message = 'Locataire ou logement introuvable.';
  end if;

  perform pg_advisory_xact_lock(
    hashtext(p_proprietaire_id::text || ':' || p_locataire_id::text)
  );
  select f.id, v.montant_restant
  into v_facture_precedente, v_montant_attendu
  from public.immobilier_v_factures v
  join public.immobilier_factures f on f.id = v.id
  where v.proprietaire_id = p_proprietaire_id
    and v.locataire_id = p_locataire_id
    and v.archive is false
    and v.montant_restant > 0
  order by v.date_limite, f.created_at
  limit 1
  for update of f;

  if v_facture_precedente is null then
    v_montant_attendu := p_montant;
  end if;
  if p_montant_recu > v_montant_attendu then
    raise exception using errcode = '22023',
      message = 'Le montant reçu dépasse le montant attendu.';
  end if;
  if v_facture_precedente is not null
    and p_montant_recu <> v_montant_attendu then
    raise exception using errcode = '22023',
      message = 'Réglez intégralement la facture ouverte avant d’en créer une nouvelle.';
  end if;
  if p_montant_recu > 0 and (
    p_date_paiement is null or p_mode_paiement is null
    or p_mode_paiement not in ('ESPECE', 'MOMO')
  ) then
    raise exception using errcode = '22023',
      message = 'La date et le mode du paiement reçu sont requis.';
  end if;

  insert into public.immobilier_factures (
    proprietaire_id, locataire_id, logement_id, nature, libelle,
    periode_debut, periode_fin, date_limite, montant, document_path,
    facture_precedente_id
  ) values (
    p_proprietaire_id, p_locataire_id, p_logement_id, p_nature,
    btrim(p_libelle), p_periode_debut, p_periode_fin, p_date_limite,
    v_montant_attendu, p_document_path, v_facture_precedente
  ) returning id into v_facture;

  if p_montant_recu > 0 then
    perform public.enregistrer_paiement_immobilier(
      p_cle_operation := gen_random_uuid(),
      p_proprietaire_id := p_proprietaire_id,
      p_locataire_id := p_locataire_id,
      p_logement_id := p_logement_id,
      p_echeance_id := null,
      p_facture_id := v_facture,
      p_nature := p_nature,
      p_sens := 'ENTREE',
      p_montant := p_montant_recu,
      p_date_paiement := p_date_paiement,
      p_periode_debut := p_periode_debut,
      p_periode_fin := p_periode_fin,
      p_mode_paiement := p_mode_paiement,
      p_reference_transaction := null,
      p_justificatif_path := null,
      p_observations := coalesce(
        nullif(btrim(p_observations), ''),
        'Versement reçu lors de la création de la facture'
      ),
      p_remboursement_de := null
    );
  end if;

  if v_facture_precedente is not null then
    update public.immobilier_factures
    set archive = true, updated_at = now()
    where id = v_facture_precedente
      and proprietaire_id = p_proprietaire_id;
  end if;
  return v_facture;
end
$function$;

revoke all on function public.creer_facture_immobiliere_avec_encaissement(
  uuid, uuid, uuid, text, text, date, bigint, date, date, text,
  bigint, date, text, text
) from public, anon;
grant execute on function public.creer_facture_immobiliere_avec_encaissement(
  uuid, uuid, uuid, text, text, date, bigint, date, date, text,
  bigint, date, text, text
) to authenticated;

create or replace function app_private.generer_factures_recurrentes_immobilier(
  p_proprietaire_id uuid,
  p_date date default (now() at time zone 'Africa/Douala')::date
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_schedule record;
  v_occurrence date;
  v_fin_periode date;
  v_count integer := 0;
  v_rows integer;
begin
  for v_schedule in
    select s.*, c.date_fin as contrat_fin, c.frequence as frequence_contrat,
      l.date_sortie, l.archive as locataire_archive
    from public.immobilier_factures_recurrentes s
    join public.immobilier_contrats c on c.id = s.contrat_id
      and c.proprietaire_id = s.proprietaire_id
    join public.immobilier_locataires l on l.id = s.locataire_id
      and l.proprietaire_id = s.proprietaire_id
    where s.active and s.proprietaire_id = p_proprietaire_id
      and s.prochaine_occurrence <= p_date
    order by s.prochaine_occurrence, s.id
    for update of s skip locked
  loop
    v_occurrence := v_schedule.prochaine_occurrence;
    while v_occurrence <= p_date loop
      if v_schedule.locataire_archive
        or (v_schedule.date_sortie is not null
          and v_schedule.date_sortie <= v_occurrence)
        or v_occurrence > least(v_schedule.date_fin, v_schedule.contrat_fin) then
        update public.immobilier_factures_recurrentes
        set active = false where id = v_schedule.id;
        exit;
      end if;
      perform pg_advisory_xact_lock(
        hashtext(
          v_schedule.proprietaire_id::text || ':' || v_schedule.locataire_id::text
        )
      );
      if exists (
        select 1 from public.immobilier_v_factures f
        where f.proprietaire_id = v_schedule.proprietaire_id
          and f.locataire_id = v_schedule.locataire_id
          and f.archive is false
          and f.montant_restant > 0
      ) then
        exit;
      end if;
      v_fin_periode := least(
        (v_occurrence + make_interval(months => v_schedule.intervalle_mois)
          - interval '1 day')::date,
        v_schedule.date_fin,
        v_schedule.contrat_fin
      );
      insert into public.immobilier_factures (
        proprietaire_id, locataire_id, logement_id, nature, libelle,
        periode_debut, periode_fin, date_limite, montant, document_path,
        facture_recurrente_id, date_occurrence
      ) values (
        v_schedule.proprietaire_id, v_schedule.locataire_id,
        v_schedule.logement_id, v_schedule.nature, v_schedule.libelle,
        v_occurrence, v_fin_periode, v_occurrence, v_schedule.montant,
        v_schedule.document_path, v_schedule.id, v_occurrence
      ) on conflict (facture_recurrente_id, date_occurrence)
        where facture_recurrente_id is not null do nothing;
      get diagnostics v_rows = row_count;
      v_count := v_count + v_rows;
      if v_schedule.frequence = 'CONTRAT'
        and v_schedule.frequence_contrat = 'TOTALITE' then
        update public.immobilier_factures_recurrentes
        set active = false where id = v_schedule.id;
        exit;
      end if;
      v_occurrence := (v_occurrence
        + make_interval(months => v_schedule.intervalle_mois))::date;
      if v_occurrence > least(v_schedule.date_fin, v_schedule.contrat_fin) then
        update public.immobilier_factures_recurrentes
        set prochaine_occurrence = v_occurrence, active = false
        where id = v_schedule.id;
        exit;
      end if;
      update public.immobilier_factures_recurrentes
      set prochaine_occurrence = v_occurrence where id = v_schedule.id;
    end loop;
  end loop;
  return v_count;
end
$function$;
revoke all on function app_private.generer_factures_recurrentes_immobilier(uuid, date)
  from public, anon, authenticated;

revoke insert, update on public.immobilier_factures from authenticated;
