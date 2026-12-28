-- Autorise une facture de loyer partiel; les paiements associés utilisent
-- la nature LOYER déjà présente dans immobilier_paiements.
alter table public.immobilier_factures
  drop constraint if exists immobilier_factures_nature_check;

alter table public.immobilier_factures
  add constraint immobilier_factures_nature_check
  check (nature in ('LOYER', 'EAU', 'ELECTRICITE', 'AUTRE_CHARGE'));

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
  v_logement uuid;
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
    or p_montant_recu is null or p_montant_recu < 0
    or p_montant_recu > p_montant then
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
  if p_montant_recu > 0 and (
    p_date_paiement is null or p_mode_paiement is null
    or p_mode_paiement not in ('ESPECE', 'MOMO', 'ORANGE_MONEY', 'VIREMENT', 'AUTRE')
  ) then
    raise exception using errcode = '22023',
      message = 'La date et le mode du paiement reçu sont requis.';
  end if;

  select l.logement_id into v_logement
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = p_proprietaire_id
    and l.archive is false;
  if not found or v_logement <> p_logement_id then
    raise exception using errcode = '23503',
      message = 'Locataire ou logement introuvable.';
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
      p_justificatif_path := null,
      p_observations := coalesce(
        nullif(btrim(p_observations), ''),
        'Versement reçu lors de la création de la facture'
      ),
      p_remboursement_de := null
    );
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
