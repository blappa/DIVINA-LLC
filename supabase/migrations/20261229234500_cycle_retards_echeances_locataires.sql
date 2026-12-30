alter table public.immobilier_factures
  add column if not exists echeance_id uuid;
do $contrainte_echeance$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'immobilier_factures_echeance_fk'
      and conrelid = 'public.immobilier_factures'::regclass
  ) then
    alter table public.immobilier_factures
      add constraint immobilier_factures_echeance_fk
      foreign key (echeance_id, proprietaire_id)
      references public.immobilier_echeances(id, proprietaire_id)
      on delete restrict;
  end if;
end
$contrainte_echeance$;
create unique index if not exists immobilier_factures_echeance_uidx
  on public.immobilier_factures (proprietaire_id, echeance_id)
  where echeance_id is not null;

alter table public.immobilier_documents_locataires
  add column if not exists contenu text,
  add column if not exists echeance_id uuid,
  alter column document_path drop not null;
do $documents_echeance$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'immobilier_documents_locataires_echeance_fk'
      and conrelid = 'public.immobilier_documents_locataires'::regclass
  ) then
    alter table public.immobilier_documents_locataires
      add constraint immobilier_documents_locataires_echeance_fk
      foreign key (echeance_id, proprietaire_id)
      references public.immobilier_echeances(id, proprietaire_id)
      on delete restrict;
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname = 'immobilier_documents_locataires_fichier_ou_texte_check'
      and conrelid = 'public.immobilier_documents_locataires'::regclass
  ) then
    alter table public.immobilier_documents_locataires
      add constraint immobilier_documents_locataires_fichier_ou_texte_check
      check (document_path is not null or nullif(btrim(contenu), '') is not null);
  end if;
end
$documents_echeance$;
create unique index if not exists immobilier_documents_echeance_categorie_uidx
  on public.immobilier_documents_locataires
    (proprietaire_id, locataire_id, echeance_id, categorie)
  where echeance_id is not null;

create or replace view public.immobilier_v_echeances
with (security_invoker = true)
as
select e.id, e.proprietaire_id, e.contrat_id, e.locataire_id, e.logement_id,
  e.periode_debut, e.periode_fin, e.date_limite, e.montant_attendu,
  coalesce(p.montant_paye, 0)::bigint as montant_paye,
  greatest(e.montant_attendu - coalesce(p.montant_paye, 0), 0)::bigint
    as montant_restant,
  greatest(
    ((now() at time zone 'Africa/Douala')::date - e.date_limite) - coalesce((
      select sum(greatest(
        least(coalesce((d.reactive_le at time zone 'Africa/Douala')::date,
          (now() at time zone 'Africa/Douala')::date),
          (now() at time zone 'Africa/Douala')::date)
        - greatest((d.desactive_le at time zone 'Africa/Douala')::date, e.date_limite),
        0
      ))::integer
      from public.immobilier_periodes_desactivation d
      where d.logement_id = e.logement_id
        and d.proprietaire_id = e.proprietaire_id
        and (d.desactive_le at time zone 'Africa/Douala')::date
          <= (now() at time zone 'Africa/Douala')::date
        and coalesce((d.reactive_le at time zone 'Africa/Douala')::date,
          (now() at time zone 'Africa/Douala')::date) > e.date_limite
    ), 0), 0) as jours_retard,
  case
    when e.montant_attendu <= coalesce(p.montant_paye, 0) then 'PAYEE'
    when lg.archive then 'SUSPENDUE'
    when e.date_limite < (now() at time zone 'Africa/Douala')::date then 'RETARD'
    when c.frequence <> 'TOTALITE'
      and e.date_limite <= (now() at time zone 'Africa/Douala')::date + 7
      then 'A_ECHEANCE'
    when coalesce(p.montant_paye, 0) > 0 then 'PARTIELLE'
    else 'A_VENIR'
  end as statut,
  e.created_at, e.updated_at, lg.archive as logement_desactive,
  c.archive as contrat_supprime, e.groupe_id
from public.immobilier_echeances e
join public.immobilier_logements lg
  on lg.id = e.logement_id and lg.proprietaire_id = e.proprietaire_id
join public.immobilier_contrats c
  on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = e.proprietaire_id
    and (p.echeance_id = e.id or p.facture_id in (
      select f.id from public.immobilier_factures f
      where f.echeance_id = e.id and f.proprietaire_id = e.proprietaire_id
    ))
) p on true;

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
  f.reference, f.facture_precedente_id, f.type_contrat, f.contrat_facture_id,
  f.echeance_id
from public.immobilier_factures f
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = f.proprietaire_id
    and (p.facture_id = f.id or
      (f.echeance_id is not null and p.echeance_id = f.echeance_id))
) p on true
left join lateral (
  select coalesce(sum(i.montant), 0)::bigint as montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
) c on true;
revoke all on public.immobilier_v_echeances from public, anon;
grant select on public.immobilier_v_echeances to authenticated;
revoke all on public.immobilier_v_factures from public, anon;
grant select on public.immobilier_v_factures to authenticated;

create or replace function app_private.generer_recu_facture_reglee(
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
  select f.* into v_facture from public.immobilier_factures f
  where f.id = p_facture_id and f.proprietaire_id = p_proprietaire_id for update;
  if not found or exists (
    select 1 from public.immobilier_recus r
    where r.proprietaire_id = p_proprietaire_id and r.facture_id = p_facture_id
      and r.type = 'PAIEMENT_FACTURE'
  ) then return; end if;

  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    into v_montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = p_proprietaire_id
    and (p.facture_id = p_facture_id or
      (v_facture.echeance_id is not null and p.echeance_id = v_facture.echeance_id));
  select coalesce(sum(i.montant), 0)::bigint into v_montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = p_facture_id and i.proprietaire_id = p_proprietaire_id;
  if v_montant_paye + v_montant_impute < v_facture.montant then return; end if;

  select p.* into v_paiement
  from public.immobilier_paiements p
  where p.proprietaire_id = p_proprietaire_id and p.sens = 'ENTREE'
    and (p.facture_id = p_facture_id or
      (v_facture.echeance_id is not null and p.echeance_id = v_facture.echeance_id))
  order by p.date_paiement desc, p.created_at desc limit 1;
  select greatest(
    (select max(p.date_paiement) from public.immobilier_paiements p
      where p.proprietaire_id = p_proprietaire_id and p.sens = 'ENTREE'
        and (p.facture_id = p_facture_id or
          (v_facture.echeance_id is not null and p.echeance_id = v_facture.echeance_id))),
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
    exit when not exists (select 1 from public.immobilier_recus r
      where r.proprietaire_id = p_proprietaire_id and r.reference = v_reference);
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
    v_date_reglement, greatest(v_date_reglement - v_facture.date_limite, 0),
    v_paiement.id, v_paiement.mode_paiement, v_paiement.reference_transaction,
    v_paiement.justificatif_path, 'ESPECE',
    coalesce(nullif(btrim(v_facture.libelle), ''), 'Paiement de facture')
      || coalesce(' · Facture ' || nullif(btrim(v_facture.reference), ''), ''),
    'VALIDEE', v_cree_par, v_cree_par, coalesce(v_paiement.created_at, now())
  ) on conflict (proprietaire_id, facture_id)
      where type = 'PAIEMENT_FACTURE' do nothing;
end
$function$;

create or replace function app_private.generer_recu_apres_paiement_facture()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare v_facture_id uuid;
begin
  v_facture_id := new.facture_id;
  if v_facture_id is null and new.echeance_id is not null then
    select f.id into v_facture_id from public.immobilier_factures f
    where f.echeance_id = new.echeance_id and f.proprietaire_id = new.proprietaire_id;
  end if;
  if v_facture_id is not null then
    perform app_private.generer_recu_facture_reglee(v_facture_id, new.proprietaire_id);
  end if;
  return new;
end
$function$;

create or replace function app_private.generer_factures_loyer_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_due record;
  v_facture_id uuid;
  v_created integer := 0;
begin
  for v_due in
    select e.* from public.immobilier_echeances e
    join public.immobilier_contrats c
      on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
    join public.immobilier_locataires l
      on l.id = e.locataire_id and l.proprietaire_id = e.proprietaire_id
    where (p_proprietaire_id is null or e.proprietaire_id = p_proprietaire_id)
      and e.date_limite <= v_today and c.archive is false and l.archive is false
    order by e.date_limite, e.id
  loop
    perform pg_advisory_xact_lock(hashtext(v_due.proprietaire_id::text || ':' || v_due.id::text));
    v_facture_id := null;
    select f.id into v_facture_id
    from public.immobilier_factures f
    where f.proprietaire_id = v_due.proprietaire_id
      and (f.echeance_id = v_due.id or (
        f.echeance_id is null and f.locataire_id = v_due.locataire_id
        and f.logement_id = v_due.logement_id and f.nature = 'LOYER'
        and f.periode_debut = v_due.periode_debut and f.periode_fin = v_due.periode_fin
      ))
    order by (f.echeance_id = v_due.id) desc, f.created_at
    limit 1 for update;
    if v_facture_id is null then
      insert into public.immobilier_factures (
        proprietaire_id, locataire_id, logement_id, nature, libelle,
        periode_debut, periode_fin, date_limite, montant, echeance_id
      ) values (
        v_due.proprietaire_id, v_due.locataire_id, v_due.logement_id, 'LOYER',
        format('Loyer du %s au %s', v_due.periode_debut, v_due.periode_fin),
        v_due.periode_debut, v_due.periode_fin, v_due.date_limite,
        v_due.montant_attendu, v_due.id
      ) returning id into v_facture_id;
      v_created := v_created + 1;
    else
      update public.immobilier_factures f set echeance_id = v_due.id
      where f.id = v_facture_id and f.echeance_id is null;
    end if;
    perform app_private.generer_recu_facture_reglee(v_facture_id, v_due.proprietaire_id);
  end loop;
  return v_created;
end
$function$;
revoke all on function app_private.generer_factures_loyer_immobilier(uuid)
  from public, anon, authenticated;

create function public.generer_factures_loyer_immobilier(p_proprietaire_id uuid)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'La génération des factures requiert un propriétaire ou un administrateur.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then v_owner := v_employee; end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;
  return app_private.generer_factures_loyer_immobilier(v_owner);
end
$function$;
revoke all on function public.generer_factures_loyer_immobilier(uuid) from public, anon;
grant execute on function public.generer_factures_loyer_immobilier(uuid) to authenticated;

create table app_private.immobilier_alertes_retards (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  groupe_id uuid not null references public.groupes(id) on delete cascade,
  echeance_id uuid not null references public.immobilier_echeances(id) on delete cascade,
  locataire_id uuid not null references public.immobilier_locataires(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  evenement text not null check (evenement in
    ('ECHEANCE_7J','ECHEANCE_JOUR','RETARD_14J','RETARD_30J','RETARD_37J','CLOTURE_AUTO')),
  titre text not null,
  message text not null,
  created_at timestamptz not null default now(),
  lue_le timestamptz,
  unique (echeance_id, employe_id, evenement)
);
alter table app_private.immobilier_alertes_retards enable row level security;
revoke all on app_private.immobilier_alertes_retards from public, anon, authenticated;

create function app_private.traiter_retards_immobilier(p_proprietaire_id uuid default null)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_due record;
  v_count integer := 0;
  v_rows integer := 0;
begin
  perform app_private.generer_factures_loyer_immobilier(p_proprietaire_id);

  insert into app_private.immobilier_alertes_retards (
    proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
    evenement, titre, message
  )
  select d.proprietaire_id, d.groupe_id, d.id, d.locataire_id, e.id,
    case when d.date_limite = v_today + 7 then 'ECHEANCE_7J' else 'ECHEANCE_JOUR' end,
    case when d.date_limite = v_today + 7
      then 'Échéance de loyer dans 7 jours'
      else 'Échéance de loyer à régler aujourd’hui' end,
    format('%s %s · échéance du %s · reste %s FCFA.',
      l.prenom, l.nom, d.date_limite, d.montant_restant)
  from public.immobilier_v_echeances d
  join public.immobilier_locataires l
    on l.id = d.locataire_id and l.proprietaire_id = d.proprietaire_id
  join public.employes e
    on e.groupe_id = d.groupe_id and e.actif is true
    and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
  where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
    and d.groupe_id is not null and d.montant_restant > 0
    and d.date_limite in (v_today + 7, v_today)
  on conflict (echeance_id, employe_id, evenement) do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  for v_due in
    select d.* from public.immobilier_v_echeances d
    where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
      and d.montant_restant > 0 and d.jours_retard >= 14
  loop
    insert into public.immobilier_notifications (
      proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
    ) values (
      v_due.proprietaire_id, 'RETARD_14J', 'ECHEANCE', v_due.id,
      v_due.date_limite + 14, 'Avertissement de retard de paiement',
      format('Votre échéance de loyer de %s FCFA présente %s jours de retard. Merci de régulariser votre situation.',
        v_due.montant_restant, v_due.jours_retard)
    ) on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
      do nothing;

    if v_due.jours_retard >= 30 then
      insert into public.immobilier_documents_locataires (
        proprietaire_id, locataire_id, groupe_id, echeance_id,
        categorie, titre, date_document, contenu, cree_par
      )
      select v_due.proprietaire_id, v_due.locataire_id, v_due.groupe_id,
        v_due.id, 'AVERTISSEMENT', 'Avertissement · retard de loyer', v_today,
        format('AVERTISSEMENT DE PAIEMENT\n\nÀ l’attention de %s %s\n\nVotre échéance de loyer du %s, d’un montant restant de %s FCFA, présente %s jours de retard. Nous vous prions de régulariser votre situation auprès de DIVINA LLC.\n\nFait le %s.',
          l.prenom, l.nom, v_due.date_limite, v_due.montant_restant,
          v_due.jours_retard, v_today), v_due.proprietaire_id
      from public.immobilier_locataires l
      where l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      on conflict (proprietaire_id, locataire_id, echeance_id, categorie)
        where echeance_id is not null do nothing;
      insert into public.immobilier_notifications (
        proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
      ) values (
        v_due.proprietaire_id, 'RETARD_30J', 'ECHEANCE', v_due.id,
        v_due.date_limite + 30, 'Avertissement de paiement créé',
        format('Un avertissement a été ajouté aux documents du profil locataire pour %s jours de retard.',
          v_due.jours_retard)
      ) on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
        do nothing;
    end if;

    if v_due.jours_retard >= 37 then
      insert into public.immobilier_documents_locataires (
        proprietaire_id, locataire_id, groupe_id, echeance_id,
        categorie, titre, date_document, contenu, cree_par
      )
      select v_due.proprietaire_id, v_due.locataire_id, v_due.groupe_id,
        v_due.id, 'MISE_EN_DEMEURE', 'Mise en demeure · loyer impayé', v_today,
        format('MISE EN DEMEURE\n\nÀ l’attention de %s %s\n\nMalgré notre précédent avertissement, l’échéance de loyer du %s reste impayée à hauteur de %s FCFA, soit %s jours de retard. Nous vous mettons en demeure de régulariser cette somme dans les meilleurs délais.\n\nFait le %s.\nDIVINA LLC',
          l.prenom, l.nom, v_due.date_limite, v_due.montant_restant,
          v_due.jours_retard, v_today), v_due.proprietaire_id
      from public.immobilier_locataires l
      where l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      on conflict (proprietaire_id, locataire_id, echeance_id, categorie)
        where echeance_id is not null do nothing;
      insert into public.immobilier_notifications (
        proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
      ) values (
        v_due.proprietaire_id, 'RETARD_37J', 'ECHEANCE', v_due.id,
        v_due.date_limite + 37, 'Mise en demeure créée',
        'Une mise en demeure a été ajoutée aux documents du profil locataire.'
      ) on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
        do nothing;
    end if;

    if v_due.jours_retard >= 44 then
      insert into public.immobilier_notifications (
        proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
      ) values (
        v_due.proprietaire_id, 'RETARD_CLOTURE_AUTO', 'ECHEANCE', v_due.id,
        v_due.date_limite + 44, 'Profil locataire clôturé automatiquement',
        format('Le profil a été clôturé et le contrat rompu après %s jours de retard de paiement. Une régularisation reste nécessaire.',
          v_due.jours_retard)
      ) on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
        do nothing;
    end if;
  end loop;

  update public.immobilier_contrats c set
    statut = 'RUPTURE', date_cloture = v_today, updated_at = now()
  where (p_proprietaire_id is null or c.proprietaire_id = p_proprietaire_id)
    and c.archive is false and c.statut = 'ACTIF'
    and exists (
      select 1 from public.immobilier_v_echeances d
      where d.proprietaire_id = c.proprietaire_id and d.locataire_id = c.locataire_id
        and d.montant_restant > 0 and d.jours_retard >= 44
    );
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  update public.immobilier_locataires l set
    statut_profil = 'CLOTURE', date_sortie = v_today, updated_at = now()
  where (p_proprietaire_id is null or l.proprietaire_id = p_proprietaire_id)
    and l.archive is false and l.statut_profil = 'ACTIF'
    and exists (
      select 1 from public.immobilier_v_echeances d
      where d.proprietaire_id = l.proprietaire_id and d.locataire_id = l.id
        and d.montant_restant > 0 and d.jours_retard >= 44
    );
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  update public.immobilier_logements g set statut = 'DISPONIBLE', updated_at = now()
  where (p_proprietaire_id is null or g.proprietaire_id = p_proprietaire_id)
    and not g.archive
    and exists (
      select 1 from public.immobilier_locataires l
      where l.proprietaire_id = g.proprietaire_id and l.logement_id = g.id
        and l.statut_profil = 'CLOTURE' and l.date_sortie = v_today
    )
    and not exists (
      select 1 from public.immobilier_locataires l
      where l.proprietaire_id = g.proprietaire_id and l.logement_id = g.id
        and l.archive is false and l.date_sortie is null
    );

  update public.immobilier_notifications n set suspendue = true
  where n.suspendue is false and n.evenement <> 'RETARD_CLOTURE_AUTO'
    and (p_proprietaire_id is null or n.proprietaire_id = p_proprietaire_id)
    and (
      (n.type_cible = 'ECHEANCE' and exists (
        select 1 from public.immobilier_echeances e
        join public.immobilier_locataires l on l.id = e.locataire_id
          and l.proprietaire_id = e.proprietaire_id
        where e.id = n.cible_id and e.proprietaire_id = n.proprietaire_id
          and l.statut_profil = 'CLOTURE'
      )) or
      (n.type_cible = 'FACTURE' and exists (
        select 1 from public.immobilier_factures f
        join public.immobilier_locataires l on l.id = f.locataire_id
          and l.proprietaire_id = f.proprietaire_id
        where f.id = n.cible_id and f.proprietaire_id = n.proprietaire_id
          and l.statut_profil = 'CLOTURE'
      ))
    );

  insert into app_private.immobilier_alertes_retards (
    proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
    evenement, titre, message
  )
  select distinct on (d.locataire_id, e.id)
    d.proprietaire_id, d.groupe_id, d.id, d.locataire_id, e.id,
    'CLOTURE_AUTO', 'Clôture automatique après 44 jours de retard',
    format('Le profil de %s %s a été clôturé et son contrat rompu après %s jours de retard.',
      l.prenom, l.nom, d.jours_retard)
  from public.immobilier_v_echeances d
  join public.immobilier_locataires l
    on l.id = d.locataire_id and l.proprietaire_id = d.proprietaire_id
  join public.employes e
    on e.groupe_id = d.groupe_id and e.actif is true
    and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
  where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
    and d.montant_restant > 0 and d.jours_retard >= 44
  order by d.locataire_id, e.id, d.jours_retard desc
  on conflict (echeance_id, employe_id, evenement) do nothing;
  get diagnostics v_rows = row_count;
  return v_count + v_rows;
end
$function$;
revoke all on function app_private.traiter_retards_immobilier(uuid)
  from public, anon, authenticated;

create function public.traiter_retards_immobilier(p_proprietaire_id uuid)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Action réservée au propriétaire ou à l’administrateur.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then v_owner := v_employee; end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;
  return app_private.traiter_retards_immobilier(v_owner);
end
$function$;
revoke all on function public.traiter_retards_immobilier(uuid) from public, anon;
grant execute on function public.traiter_retards_immobilier(uuid) to authenticated;

drop function if exists public.notifications_actions_immobilier();
create function public.notifications_actions_immobilier()
returns table (
  id uuid, action_id uuid, destinataire_id uuid, role_destinataire text,
  titre text, message text, created_at timestamptz,
  type_notification text, locataire_id uuid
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
    al.created_at, 'ACTION'::text, null::uuid
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null and a.statut in ('VALIDEE','REFUSEE')
  union all
  select a.id, a.id, a.proprietaire_id, 'PROPRIETAIRE',
    'Action immobilière à valider', a.titre || ' - ' || a.details,
    a.soumise_le, 'ACTION'::text, null::uuid
  from public.immobilier_actions_gestionnaires a
  where public.current_employe_role() = 'PROPRIETAIRE'
    and a.proprietaire_id = public.current_employe_id()
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE' and a.notifie_le is null
  union all
  select a.id, a.id, e.id, e.role, 'Action immobilière à valider',
    a.titre || ' - ' || a.details, al.created_at, 'ACTION'::text, null::uuid
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where e.id = public.current_employe_id() and e.role = 'ADMINISTRATEUR'
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE' and al.lue_le is null
  union all
  select r.id, r.id, e.id, e.role, 'Reçu à valider',
    format('Reçu %s · %s %s · %s', r.reference, l.prenom, l.nom, r.description),
    al.created_at, 'RECU'::text, r.locataire_id
  from app_private.immobilier_alertes_recus al
  join public.immobilier_recus r on r.id = al.recu_id
  join public.employes e on e.id = al.employe_id
  join public.immobilier_locataires l
    on l.id = r.locataire_id and l.proprietaire_id = r.proprietaire_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null and r.statut = 'EN_ATTENTE_PROPRIETAIRE'
  union all
  select al.id, al.id, e.id, e.role, al.titre, al.message,
    al.created_at, 'RETARD_PAIEMENT'::text, al.locataire_id
  from app_private.immobilier_alertes_retards al
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id() and al.lue_le is null
  order by 7 desc
$function$;
revoke all on function public.notifications_actions_immobilier()
  from public, anon, authenticated;
grant execute on function public.notifications_actions_immobilier()
  to authenticated;

create or replace function public.marquer_action_immobilier_notifiee(p_action_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  update app_private.immobilier_alertes_actions set lue_le = now()
  where action_id = p_action_id and employe_id = public.current_employe_id()
    and lue_le is null;
  update app_private.immobilier_alertes_recus set lue_le = now()
  where recu_id = p_action_id and employe_id = public.current_employe_id()
    and lue_le is null;
  update app_private.immobilier_alertes_retards set lue_le = now()
  where id = p_action_id and employe_id = public.current_employe_id()
    and lue_le is null;
  if public.current_employe_role() = 'PROPRIETAIRE' then
    update public.immobilier_actions_gestionnaires set notifie_le = now()
    where id = p_action_id and proprietaire_id = public.current_employe_id()
      and statut = 'EN_ATTENTE_PROPRIETAIRE';
  end if;
end
$function$;
revoke all on function public.marquer_action_immobilier_notifiee(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_action_immobilier_notifiee(uuid)
  to authenticated;

create or replace function app_private.empecher_notification_locataire_cloture()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.type_cible = 'ECHEANCE' and exists (
    select 1 from public.immobilier_echeances e
    join public.immobilier_locataires l on l.id = e.locataire_id
      and l.proprietaire_id = e.proprietaire_id
    where e.id = new.cible_id and e.proprietaire_id = new.proprietaire_id
      and l.statut_profil = 'CLOTURE'
  ) then return null; end if;
  if new.type_cible = 'FACTURE' and exists (
    select 1 from public.immobilier_factures f
    join public.immobilier_locataires l on l.id = f.locataire_id
      and l.proprietaire_id = f.proprietaire_id
    where f.id = new.cible_id and f.proprietaire_id = new.proprietaire_id
      and l.statut_profil = 'CLOTURE'
  ) then return null; end if;
  return new;
end
$function$;
revoke all on function app_private.empecher_notification_locataire_cloture()
  from public, anon, authenticated;
create trigger immobilier_empecher_notification_cloture
before insert on public.immobilier_notifications
for each row execute function app_private.empecher_notification_locataire_cloture();

do $cron$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job
    where jobname = 'immobilier-retards-quotidiens';
    perform cron.schedule(
      'immobilier-retards-quotidiens', '5 0 * * *',
      'select app_private.traiter_retards_immobilier(null)'
    );
  end if;
end
$cron$;

notify pgrst, 'reload schema';
