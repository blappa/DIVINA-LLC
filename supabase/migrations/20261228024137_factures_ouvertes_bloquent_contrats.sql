alter table public.immobilier_factures
  add column if not exists reference text,
  add column if not exists facture_precedente_id uuid;

update public.immobilier_factures f
set reference = 'FIM-' ||
  coalesce(
    nullif(left(upper(regexp_replace(coalesce(l.reference, ''), '[^A-Za-z0-9]', '', 'g')), 12), ''),
    'LOG'
  ) || '-' || to_char(f.date_limite, 'DDMMYYYY') || '-' ||
  upper(left(replace(f.id::text, '-', ''), 8))
from public.immobilier_logements l
where l.id = f.logement_id
  and f.reference is null;

update public.immobilier_factures f
set reference = 'FIM-LOG-' || to_char(f.date_limite, 'DDMMYYYY') || '-' ||
  upper(left(replace(f.id::text, '-', ''), 8))
where f.reference is null;

alter table public.immobilier_factures
  alter column reference set not null;

create unique index if not exists immobilier_factures_proprietaire_reference_uidx
  on public.immobilier_factures (proprietaire_id, reference);

do $block$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'immobilier_factures_precedente_proprietaire_fkey'
      and conrelid = 'public.immobilier_factures'::regclass
  ) then
    alter table public.immobilier_factures
      add constraint immobilier_factures_precedente_proprietaire_fkey
      foreign key (facture_precedente_id, proprietaire_id)
      references public.immobilier_factures (id, proprietaire_id)
      on delete restrict;
  end if;
end
$block$;

create index if not exists immobilier_factures_precedente_idx
  on public.immobilier_factures (facture_precedente_id)
  where facture_precedente_id is not null;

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
      and f.nature = new.nature
      and f.archive is false
      and f.montant_restant > 0
    order by f.date_limite, f.created_at
    limit 1;
    new.facture_precedente_id := v_precedente;
  end if;
  return new;
end
$function$;

revoke all on function app_private.generer_reference_facture_immobiliere()
  from public, anon, authenticated;

drop trigger if exists immobilier_factures_reference_biu
  on public.immobilier_factures;
create trigger immobilier_factures_reference_biu
before insert on public.immobilier_factures
for each row execute function app_private.generer_reference_facture_immobiliere();

create or replace view public.immobilier_v_factures
with (security_invoker = true)
as
select f.id, f.proprietaire_id, f.locataire_id, f.logement_id, f.nature,
  f.libelle, f.periode_debut, f.periode_fin, f.date_limite, f.montant,
  f.document_path,
  (coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0))::bigint
    as montant_paye,
  greatest(f.montant - coalesce(p.montant_paye, 0)
    - coalesce(c.montant_impute, 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - f.date_limite), 0)
    as jours_retard,
  case
    when f.montant <= coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0)
      then 'PAYEE'
    when coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0) > 0
      then 'INSUFFISANTE'
    when f.date_limite < (now() at time zone 'Africa/Douala')::date
      then 'RETARD'
    else 'OUVERTE'
  end as statut,
  f.archive, f.created_at, f.updated_at,
  f.facture_recurrente_id, f.date_occurrence,
  coalesce(c.montant_impute, 0)::bigint as montant_caution_impute,
  f.reference, f.facture_precedente_id
from public.immobilier_factures f
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.facture_id = f.id and p.proprietaire_id = f.proprietaire_id
) p on true
left join lateral (
  select coalesce(sum(i.montant), 0)::bigint as montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
) c on true;

revoke all on public.immobilier_v_factures from public, anon;
grant select on public.immobilier_v_factures to authenticated;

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

  select f.id into v_facture_precedente
  from public.immobilier_v_factures f
  where f.proprietaire_id = p_proprietaire_id
    and f.locataire_id = p_locataire_id
    and f.nature = p_nature
    and f.archive is false
    and f.montant_restant > 0
  order by f.date_limite, f.created_at
  limit 1;

  insert into public.immobilier_factures (
    proprietaire_id, locataire_id, logement_id, nature, libelle,
    periode_debut, periode_fin, date_limite, montant, document_path,
    facture_precedente_id
  ) values (
    p_proprietaire_id, p_locataire_id, p_logement_id, p_nature,
    btrim(p_libelle), p_periode_debut, p_periode_fin, p_date_limite,
    p_montant, p_document_path, v_facture_precedente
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

create or replace function app_private.bloquer_contrat_si_facture_ouverte()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_count integer;
  v_total bigint;
begin
  perform pg_advisory_xact_lock(
    hashtext(new.proprietaire_id::text || ':' || new.locataire_id::text)
  );
  select count(*)::integer, coalesce(sum(v.montant_restant), 0)::bigint
  into v_count, v_total
  from public.immobilier_v_factures v
  where v.proprietaire_id = new.proprietaire_id
    and v.locataire_id = new.locataire_id
    and v.archive is false
    and v.montant_restant > 0;

  if v_count > 0 then
    raise exception using errcode = '23514',
      message = format(
        'Contrat bloqué : %s facture(s) ouverte(s), solde dû %s FCFA. Réglez toutes les factures avant de créer ou renouveler le contrat.',
        v_count, v_total
      );
  end if;
  return new;
end
$function$;

revoke all on function app_private.bloquer_contrat_si_facture_ouverte()
  from public, anon, authenticated;

drop trigger if exists immobilier_contrats_factures_ouvertes_bi
  on public.immobilier_contrats;
create trigger immobilier_contrats_factures_ouvertes_bi
before insert on public.immobilier_contrats
for each row execute function app_private.bloquer_contrat_si_facture_ouverte();
