alter table public.immobilier_recus
  add column facture_id uuid,
  add column montant_paye bigint not null default 0,
  add column montant_impute bigint not null default 0,
  add column date_paiement date,
  add column jours_retard integer not null default 0,
  add column paiement_id uuid,
  add column mode_paiement text,
  add column reference_transaction text,
  add column justificatif_path text;

alter table public.immobilier_recus
  drop constraint immobilier_recus_type_check,
  add constraint immobilier_recus_type_check
    check (type in ('REMBOURSEMENT_CAUTION', 'AUTRE', 'PAIEMENT_FACTURE')),
  add constraint immobilier_recus_facture_fk
    foreign key (facture_id, proprietaire_id)
    references public.immobilier_factures(id, proprietaire_id) on delete restrict,
  add constraint immobilier_recus_paiement_fk
    foreign key (paiement_id, proprietaire_id)
    references public.immobilier_paiements(id, proprietaire_id) on delete restrict,
  add constraint immobilier_recus_facture_fields_check check (
    (type = 'PAIEMENT_FACTURE') = (facture_id is not null)
    and (type <> 'PAIEMENT_FACTURE' or
      (montant_paye >= 0 and montant_impute >= 0
        and montant_paye + montant_impute > 0 and date_paiement is not null
        and jours_retard >= 0 and statut = 'VALIDEE'))
  ),
  add constraint immobilier_recus_payment_mode_check check (
    mode_paiement is null or mode_paiement in
      ('ESPECE', 'MOMO', 'ORANGE_MONEY', 'VIREMENT', 'AUTRE')
  );

create unique index immobilier_recus_facture_unique
  on public.immobilier_recus (proprietaire_id, facture_id)
  where type = 'PAIEMENT_FACTURE';

create index immobilier_recus_facture_locataire_idx
  on public.immobilier_recus (proprietaire_id, locataire_id, date_paiement desc)
  where type = 'PAIEMENT_FACTURE';

create function app_private.generer_recu_facture_reglee(
  p_facture_id uuid,
  p_proprietaire_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_facture public.immobilier_factures%rowtype;
  v_paiement public.immobilier_paiements%rowtype;
  v_montant_paye bigint;
  v_montant_impute bigint;
  v_date_reglement date;
  v_cree_par uuid;
  v_reference text;
  v_essai integer := 0;
begin
  if p_facture_id is null or p_proprietaire_id is null then return; end if;
  perform pg_advisory_xact_lock(hashtext(p_proprietaire_id::text || ':' || p_facture_id::text));

  select f.* into v_facture
  from public.immobilier_factures f
  where f.id = p_facture_id and f.proprietaire_id = p_proprietaire_id
  for update;
  if not found then return; end if;

  if exists (
    select 1 from public.immobilier_recus r
    where r.proprietaire_id = p_proprietaire_id
      and r.facture_id = p_facture_id and r.type = 'PAIEMENT_FACTURE'
  ) then return; end if;

  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    into v_montant_paye
  from public.immobilier_paiements p
  where p.facture_id = p_facture_id and p.proprietaire_id = p_proprietaire_id;
  select coalesce(sum(i.montant), 0)::bigint into v_montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = p_facture_id and i.proprietaire_id = p_proprietaire_id;

  if v_montant_paye + v_montant_impute < v_facture.montant then
    return;
  end if;

  select p.* into v_paiement
  from public.immobilier_paiements p
  where p.facture_id = p_facture_id and p.proprietaire_id = p_proprietaire_id
    and p.sens = 'ENTREE'
  order by p.date_paiement desc, p.created_at desc
  limit 1;
  select greatest(
    (select max(p.date_paiement)
     from public.immobilier_paiements p
     where p.facture_id = p_facture_id
       and p.proprietaire_id = p_proprietaire_id and p.sens = 'ENTREE'),
    (select (max(i.created_at) at time zone 'Africa/Douala')::date
     from public.immobilier_imputations_caution i
     where i.facture_id = p_facture_id and i.proprietaire_id = p_proprietaire_id)
  ) into v_date_reglement;
  if v_paiement.id is not null then
    v_cree_par := v_paiement.cree_par;
  else
    select i.cree_par into v_cree_par
    from public.immobilier_imputations_caution i
    where i.facture_id = p_facture_id and i.proprietaire_id = p_proprietaire_id
    order by i.created_at desc limit 1;
  end if;
  if v_date_reglement is null or v_cree_par is null then return; end if;

  perform pg_advisory_xact_lock(hashtext(p_proprietaire_id::text || ':recu-reference'));
  loop
    v_reference := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 4));
    v_reference := substr(v_reference, 1, 2) || '-' || substr(v_reference, 3, 2);
    exit when not exists (
      select 1 from public.immobilier_recus r
      where r.proprietaire_id = p_proprietaire_id and r.reference = v_reference
    );
    v_essai := v_essai + 1;
    if v_essai > 100 then
      raise exception using errcode = '54000', message = 'Impossible de generer une reference de recu unique.';
    end if;
  end loop;

  insert into public.immobilier_recus (
    proprietaire_id, locataire_id, facture_id, reference, type,
    montant_paye, montant_impute, date_paiement, jours_retard, paiement_id,
    mode_paiement, reference_transaction, justificatif_path,
    compte_tresorerie, description, statut, cree_par, valide_par, valide_le
  ) values (
    p_proprietaire_id, v_facture.locataire_id, p_facture_id, v_reference,
    'PAIEMENT_FACTURE', greatest(v_montant_paye, 0), v_montant_impute,
    v_date_reglement,
    greatest(v_date_reglement - v_facture.date_limite, 0), v_paiement.id,
    v_paiement.mode_paiement, v_paiement.reference_transaction,
    v_paiement.justificatif_path, 'ESPECE',
    coalesce(nullif(btrim(v_facture.libelle), ''), 'Paiement de facture')
      || coalesce(' · Facture ' || nullif(btrim(v_facture.reference), ''), ''),
    'VALIDEE', v_cree_par, v_cree_par, coalesce(v_paiement.created_at, now())
  ) on conflict (proprietaire_id, facture_id)
      where type = 'PAIEMENT_FACTURE' do nothing;
end
$function$;
revoke all on function app_private.generer_recu_facture_reglee(uuid, uuid)
  from public, anon, authenticated;

create function app_private.generer_recu_apres_paiement_facture()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.facture_id is not null then
    perform app_private.generer_recu_facture_reglee(new.facture_id, new.proprietaire_id);
  end if;
  return new;
end
$function$;
revoke all on function app_private.generer_recu_apres_paiement_facture()
  from public, anon, authenticated;
create trigger immobilier_generer_recu_apres_paiement_facture
after insert on public.immobilier_paiements
for each row execute function app_private.generer_recu_apres_paiement_facture();

create function app_private.generer_recu_apres_imputation_caution()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.generer_recu_facture_reglee(new.facture_id, new.proprietaire_id);
  return new;
end
$function$;
revoke all on function app_private.generer_recu_apres_imputation_caution()
  from public, anon, authenticated;
create trigger immobilier_generer_recu_apres_imputation_caution
after insert or update of montant on public.immobilier_imputations_caution
for each row execute function app_private.generer_recu_apres_imputation_caution();

do $backfill$
declare
  v_facture record;
begin
  for v_facture in
    select distinct f.id, f.proprietaire_id
    from public.immobilier_factures f
    where exists (
      select 1 from public.immobilier_paiements p
      where p.facture_id = f.id and p.proprietaire_id = f.proprietaire_id
        and p.sens = 'ENTREE'
    ) or exists (
      select 1 from public.immobilier_imputations_caution i
      where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
    )
  loop
    perform app_private.generer_recu_facture_reglee(v_facture.id, v_facture.proprietaire_id);
  end loop;
end
$backfill$;
