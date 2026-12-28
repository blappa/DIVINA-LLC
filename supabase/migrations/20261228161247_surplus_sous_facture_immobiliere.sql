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
  p_justificatif_path text,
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
  v_facture_ouverte uuid;
  v_logement uuid;
  v_montant_attendu bigint;
  v_nature_facture text;
  v_reference_facture text;
  v_periode_debut date;
  v_periode_fin date;
  v_numero_sous_facture integer;
  v_surplus bigint;
  v_facture_surplus uuid;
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
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> p_proprietaire_id::text then
    raise exception using errcode = '42501',
      message = 'Reçu de paiement invalide.';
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
  select f.id, v.montant_restant, f.nature, f.reference,
    f.periode_debut, f.periode_fin
  into v_facture_ouverte, v_montant_attendu, v_nature_facture,
    v_reference_facture, v_periode_debut, v_periode_fin
  from public.immobilier_v_factures v
  join public.immobilier_factures f on f.id = v.id
  where v.proprietaire_id = p_proprietaire_id
    and v.locataire_id = p_locataire_id
    and v.archive is false
    and v.montant_restant > 0
  order by v.date_limite, f.created_at
  limit 1
  for update of f;

  if v_facture_ouverte is not null then
    if p_nature is distinct from v_nature_facture then
      raise exception using errcode = '22023',
        message = 'La sous-facture doit garder la nature de la facture mère.';
    end if;
    if p_montant_recu <= 0 then
      raise exception using errcode = '22023',
        message = 'Saisissez un versement positif.';
    end if;
    if p_montant <> v_montant_attendu then
      raise exception using errcode = '40001',
        message = 'Le solde de la facture a changé. Rechargez le formulaire.';
    end if;
    v_surplus := greatest(p_montant_recu - v_montant_attendu, 0);
    if p_date_paiement is null or p_mode_paiement is null
      or p_mode_paiement not in ('ESPECE', 'MOMO') then
      raise exception using errcode = '22023',
        message = 'La date et le mode du paiement reçu sont requis.';
    end if;

    select count(*)::integer + 1 into v_numero_sous_facture
    from public.immobilier_paiements p
    where p.proprietaire_id = p_proprietaire_id
      and p.facture_id = v_facture_ouverte
      and p.sens = 'ENTREE';

    perform public.enregistrer_paiement_immobilier(
      p_cle_operation := gen_random_uuid(),
      p_proprietaire_id := p_proprietaire_id,
      p_locataire_id := p_locataire_id,
      p_logement_id := p_logement_id,
      p_echeance_id := null,
      p_facture_id := v_facture_ouverte,
      p_nature := v_nature_facture,
      p_sens := 'ENTREE',
      p_montant := least(p_montant_recu, v_montant_attendu),
      p_date_paiement := p_date_paiement,
      p_periode_debut := v_periode_debut,
      p_periode_fin := v_periode_fin,
      p_mode_paiement := p_mode_paiement,
      p_reference_transaction := null,
      p_justificatif_path := coalesce(p_justificatif_path, p_document_path),
      p_observations := coalesce(
        nullif(btrim(p_observations), ''),
        format('Sous-facture %s · facture mère %s',
          v_numero_sous_facture, v_reference_facture)
      ),
      p_remboursement_de := null
    );
    if v_surplus > 0 then
      if exists (select 1 from public.immobilier_v_factures f
        where f.proprietaire_id = p_proprietaire_id and f.locataire_id = p_locataire_id
          and f.archive is false and f.montant_restant > 0) then
        raise exception using errcode = '22023',
          message = 'D’autres factures sont encore ouvertes. Réglez-les avant de créer les autres frais.';
      end if;
      insert into public.immobilier_factures (
        proprietaire_id, locataire_id, logement_id, nature, libelle, date_limite, montant
      ) values (
        p_proprietaire_id, p_locataire_id, p_logement_id, 'AUTRE_CHARGE',
        format('Autre frais · surplus du règlement %s', v_reference_facture), p_date_paiement, v_surplus
      ) returning id into v_facture_surplus;
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(), p_proprietaire_id := p_proprietaire_id,
        p_locataire_id := p_locataire_id, p_logement_id := p_logement_id,
        p_echeance_id := null, p_facture_id := v_facture_surplus,
        p_nature := 'AUTRE_CHARGE', p_sens := 'ENTREE', p_montant := v_surplus,
        p_date_paiement := p_date_paiement, p_periode_debut := null, p_periode_fin := null,
        p_mode_paiement := p_mode_paiement, p_reference_transaction := null,
        p_justificatif_path := coalesce(p_justificatif_path, p_document_path),
        p_observations := format('Surplus du règlement de la facture %s', v_reference_facture),
        p_remboursement_de := null
      );
    end if;
    return v_facture_ouverte;
  end if;

  if p_montant_recu > p_montant then
    raise exception using errcode = '22023',
      message = 'Le montant reçu dépasse le montant attendu.';
  end if;
  if p_montant_recu > 0 and (
    p_date_paiement is null or p_mode_paiement is null
    or p_mode_paiement not in ('ESPECE', 'MOMO')
  ) then
    raise exception using errcode = '22023',
      message = 'La date et le mode du paiement reçu sont requis.';
  end if;
  if p_montant_recu = 0 and p_justificatif_path is not null then
    raise exception using errcode = '22023',
      message = 'Un reçu doit être rattaché à un versement.';
  end if;

  insert into public.immobilier_factures (
    proprietaire_id, locataire_id, logement_id, nature, libelle,
    periode_debut, periode_fin, date_limite, montant, document_path
  ) values (
    p_proprietaire_id, p_locataire_id, p_logement_id, p_nature,
    btrim(p_libelle), p_periode_debut, p_periode_fin, p_date_limite,
    p_montant, p_document_path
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
      p_justificatif_path := p_justificatif_path,
      p_observations := coalesce(
        nullif(btrim(p_observations), ''),
        'Sous-facture 1 · versement reçu à la création de la facture mère'
      ),
      p_remboursement_de := null
    );
  end if;
  return v_facture;
end
$function$;
notify pgrst, 'reload schema';
