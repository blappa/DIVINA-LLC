-- Désactivation réversible des logements, suspension des échéances/alertes,
-- édition de l'identité d'un logement et dossier documentaire des locataires.

alter table public.immobilier_logements
  add column if not exists nom text not null default '',
  add column if not exists desactive_le timestamptz,
  add column if not exists desactive_par uuid references public.employes(id) on delete set null,
  add column if not exists motif_desactivation text;
alter table public.immobilier_immeubles
  add column if not exists supprime_le timestamptz,
  add column if not exists supprime_par uuid references public.employes(id) on delete set null;
alter table public.immobilier_locataires
  add column if not exists date_sortie date,
  add column if not exists cree_par uuid
    references public.employes(id) on delete set null;

alter table public.immobilier_notifications
  add column if not exists suspendue boolean not null default false;
alter table public.immobilier_contrats
  add column if not exists archive boolean not null default false,
  add column if not exists supprime_le timestamptz,
  add column if not exists supprime_par uuid references public.employes(id) on delete set null,
  add column if not exists versement_initial_annonce bigint not null default 0
    check (versement_initial_annonce >= 0),
  add column if not exists date_versement_initial date,
  add column if not exists versement_initial_confirme boolean not null default false,
  add column if not exists confirme_par_proprietaire boolean not null default false,
  add column if not exists confirme_le timestamptz,
  add column if not exists confirme_par uuid references public.employes(id) on delete set null,
  add column if not exists index_eau numeric(12,2) not null default 0
    check (index_eau >= 0),
  add column if not exists index_electricite numeric(12,2) not null default 0
    check (index_electricite >= 0);

alter table public.immobilier_contrats
  drop constraint if exists immobilier_contrats_frequence_check;
alter table public.immobilier_contrats
  add constraint immobilier_contrats_frequence_check
  check (frequence in (
    'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE',
    'ANNUELLE','PERSONNALISEE','TOTALITE'
  ));

create table if not exists public.immobilier_periodes_desactivation (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  logement_id uuid not null references public.immobilier_logements(id) on delete restrict,
  desactive_le timestamptz not null default now(),
  desactive_par uuid references public.employes(id) on delete set null,
  motif text not null,
  reactive_le timestamptz,
  reactive_par uuid references public.employes(id) on delete set null,
  prochaine_echeance date,
  created_at timestamptz not null default now(),
  check (reactive_le is null or reactive_le >= desactive_le)
);
create unique index if not exists immobilier_periode_desactivation_ouverte_idx
  on public.immobilier_periodes_desactivation(logement_id)
  where reactive_le is null;
create index if not exists immobilier_periodes_desactivation_logement_idx
  on public.immobilier_periodes_desactivation(proprietaire_id, logement_id, desactive_le desc);

create table if not exists public.immobilier_documents_locataires (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  categorie text not null check (categorie in (
    'CONTRAT','INTERPELLATION','MISE_EN_DEMEURE','AVERTISSEMENT','RECU',
    'TAXE','IMPORT','DROIT_ENREGISTREMENT','FACTURE','AUTRE'
  )),
  titre text not null check (length(btrim(titre)) > 0),
  date_document date not null,
  document_path text not null,
  cree_par uuid references public.employes(id) on delete set null,
  created_at timestamptz not null default now(),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict
);
create index if not exists immobilier_documents_locataire_date_idx
  on public.immobilier_documents_locataires(proprietaire_id, locataire_id, date_document desc);

alter table public.immobilier_immeubles
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_logements
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict,
  add column if not exists supprime_le timestamptz,
  add column if not exists supprime_par uuid references public.employes(id) on delete set null;
alter table public.immobilier_locataires
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_contrats
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_echeances
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_factures
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_paiements
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_depenses
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_notifications
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_periodes_desactivation
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.immobilier_documents_locataires
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
alter table public.tresorerie_mouvements
  add column if not exists date_comptable timestamptz;

do $backfill_groups$
declare v_table text;
begin
  foreach v_table in array array[
    'immobilier_immeubles','immobilier_logements','immobilier_locataires',
    'immobilier_contrats','immobilier_echeances','immobilier_factures',
    'immobilier_paiements','immobilier_depenses','immobilier_notifications',
    'immobilier_periodes_desactivation','immobilier_documents_locataires'
  ] loop
    execute format(
      'update public.%I x set groupe_id = e.groupe_id from public.employes e where e.id = x.proprietaire_id and x.groupe_id is null',
      v_table
    );
    execute format('create index if not exists %I on public.%I(groupe_id)',
      v_table || '_groupe_id_idx', v_table);
  end loop;
end
$backfill_groups$;

create or replace function app_private.definir_groupe_immobilier_ligne()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_data jsonb := to_jsonb(new);
  v_logement uuid;
  v_contrat uuid;
  v_locataire uuid;
  v_cible uuid;
  v_type_cible text;
  v_groupe uuid;
begin
  if tg_op = 'INSERT' then
    v_logement := nullif(v_data ->> 'logement_id', '')::uuid;
    v_contrat := nullif(v_data ->> 'contrat_id', '')::uuid;
    v_locataire := nullif(v_data ->> 'locataire_id', '')::uuid;
    v_cible := nullif(v_data ->> 'cible_id', '')::uuid;
    v_type_cible := v_data ->> 'type_cible';
    if v_logement is null and v_contrat is not null then
      select c.logement_id into v_logement
      from public.immobilier_contrats c where c.id = v_contrat;
    end if;
    if v_logement is null and v_type_cible = 'ECHEANCE' then
      select e.logement_id into v_logement
      from public.immobilier_echeances e where e.id = v_cible;
    elsif v_logement is null and v_type_cible = 'FACTURE' then
      select f.logement_id into v_logement
      from public.immobilier_factures f where f.id = v_cible;
    elsif v_logement is null and v_type_cible = 'CONTRAT' then
      select c.logement_id into v_logement
      from public.immobilier_contrats c where c.id = v_cible;
    end if;
    if v_logement is not null then
      select l.groupe_id into v_groupe
      from public.immobilier_logements l where l.id = v_logement;
    elsif v_locataire is not null then
      select l.groupe_id into v_groupe
      from public.immobilier_locataires l where l.id = v_locataire;
    end if;
    if v_groupe is null then
      select e.groupe_id into v_groupe
      from public.employes e where e.id = new.proprietaire_id;
    end if;
    new.groupe_id := v_groupe;
  end if;
  return new;
end
$function$;
revoke all on function app_private.definir_groupe_immobilier_ligne()
  from public, anon, authenticated;
do $group_triggers$
declare v_table text;
begin
  foreach v_table in array array[
    'immobilier_immeubles','immobilier_logements','immobilier_locataires',
    'immobilier_contrats','immobilier_echeances','immobilier_factures',
    'immobilier_paiements','immobilier_depenses','immobilier_notifications',
    'immobilier_periodes_desactivation','immobilier_documents_locataires'
  ] loop
    execute format('drop trigger if exists immobilier_groupe_auto on public.%I', v_table);
    execute format(
      'create trigger immobilier_groupe_auto before insert on public.%I for each row execute function app_private.definir_groupe_immobilier_ligne()',
      v_table
    );
  end loop;
end
$group_triggers$;

create or replace function app_private.definir_date_tresorerie_immobiliere()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.source_transaction = 'IMMOBILIER' and new.immobilier_paiement_id is not null then
    select p.date_paiement::timestamp at time zone 'Africa/Douala', p.groupe_id
      into new.date_comptable, new.groupe_id
    from public.immobilier_paiements p
    where p.id = new.immobilier_paiement_id;
  elsif new.source_transaction = 'IMMOBILIER' and new.immobilier_depense_id is not null then
    select d.date_depense::timestamp at time zone 'Africa/Douala', d.groupe_id
      into new.date_comptable, new.groupe_id
    from public.immobilier_depenses d
    where d.id = new.immobilier_depense_id;
  end if;
  return new;
end
$function$;
revoke all on function app_private.definir_date_tresorerie_immobiliere()
  from public, anon, authenticated;
drop trigger if exists tresorerie_date_immobiliere
  on public.tresorerie_mouvements;
create trigger tresorerie_date_immobiliere
  before insert on public.tresorerie_mouvements
  for each row execute function app_private.definir_date_tresorerie_immobiliere();

update public.tresorerie_mouvements m set
  date_comptable = p.date_paiement::timestamp at time zone 'Africa/Douala',
  groupe_id = p.groupe_id
from public.immobilier_paiements p
where m.immobilier_paiement_id = p.id and m.source_transaction = 'IMMOBILIER';
update public.tresorerie_mouvements m set
  date_comptable = d.date_depense::timestamp at time zone 'Africa/Douala',
  groupe_id = d.groupe_id
from public.immobilier_depenses d
where m.immobilier_depense_id = d.id and m.source_transaction = 'IMMOBILIER';

alter table public.immobilier_periodes_desactivation enable row level security;
drop policy if exists immobilier_periodes_desactivation_select
  on public.immobilier_periodes_desactivation;
create policy immobilier_periodes_desactivation_select
  on public.immobilier_periodes_desactivation for select to authenticated
  using (app_private.immobilier_peut_gerer(proprietaire_id));
grant select on public.immobilier_periodes_desactivation to authenticated;
revoke all on public.immobilier_periodes_desactivation from public, anon;

alter table public.immobilier_documents_locataires enable row level security;
drop policy if exists immobilier_documents_locataires_select
  on public.immobilier_documents_locataires;
drop policy if exists immobilier_documents_locataires_insert
  on public.immobilier_documents_locataires;
create policy immobilier_documents_locataires_select
  on public.immobilier_documents_locataires for select to authenticated
  using (app_private.immobilier_peut_gerer(proprietaire_id));
create policy immobilier_documents_locataires_insert
  on public.immobilier_documents_locataires for insert to authenticated
  with check (
    app_private.immobilier_peut_gerer(proprietaire_id)
    and (cree_par is null or cree_par = public.current_employe_id())
    and split_part(document_path, '/', 1) = proprietaire_id::text
  );
grant select, insert on public.immobilier_documents_locataires to authenticated;
revoke all on public.immobilier_documents_locataires from public, anon;

-- Les notifications suspendues ne sont invisibles que pendant la désactivation.
drop policy if exists immobilier_notifications_select on public.immobilier_notifications;
create policy immobilier_notifications_select
  on public.immobilier_notifications for select to authenticated
  using (
    app_private.immobilier_autorise_proprietaire(proprietaire_id)
    and suspendue is false
  );
update public.immobilier_notifications n set suspendue = true
where n.suspendue is false and (
  (n.type_cible = 'ECHEANCE' and exists (
    select 1 from public.immobilier_echeances e
    join public.immobilier_logements g on g.id = e.logement_id
      and g.proprietaire_id = e.proprietaire_id
    where e.id = n.cible_id and e.proprietaire_id = n.proprietaire_id
      and g.archive is true
  )) or (n.type_cible = 'FACTURE' and exists (
    select 1 from public.immobilier_factures f
    join public.immobilier_logements g on g.id = f.logement_id
      and g.proprietaire_id = f.proprietaire_id
    where f.id = n.cible_id and f.proprietaire_id = n.proprietaire_id
      and g.archive is true
  )) or (n.type_cible = 'CONTRAT' and exists (
    select 1 from public.immobilier_contrats c
    join public.immobilier_logements g on g.id = c.logement_id
      and g.proprietaire_id = c.proprietaire_id
    where c.id = n.cible_id and c.proprietaire_id = n.proprietaire_id
      and g.archive is true
  ))
);

drop policy if exists immobilier_contrats_select on public.immobilier_contrats;
create policy immobilier_contrats_select on public.immobilier_contrats
  for select to authenticated
  using (app_private.immobilier_autorise_proprietaire(proprietaire_id));
drop policy if exists immobilier_contrats_update on public.immobilier_contrats;
drop policy if exists immobilier_locataires_update on public.immobilier_locataires;
drop policy if exists immobilier_immeubles_update on public.immobilier_immeubles;
drop policy if exists immobilier_logements_update on public.immobilier_logements;

create or replace function app_private.notification_logement_actif()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_logement uuid;
  v_archive boolean;
begin
  if new.type_cible = 'ECHEANCE' then
    select logement_id into v_logement from public.immobilier_echeances
    where id = new.cible_id and proprietaire_id = new.proprietaire_id;
  elsif new.type_cible = 'FACTURE' then
    select logement_id into v_logement from public.immobilier_factures
    where id = new.cible_id and proprietaire_id = new.proprietaire_id;
  elsif new.type_cible = 'CONTRAT' then
    select logement_id into v_logement from public.immobilier_contrats
    where id = new.cible_id and proprietaire_id = new.proprietaire_id;
  end if;
  if v_logement is not null then
    select archive into v_archive from public.immobilier_logements
    where id = v_logement and proprietaire_id = new.proprietaire_id;
    if coalesce(v_archive, true) then return null; end if;
  end if;
  return new;
end
$function$;
revoke all on function app_private.notification_logement_actif()
  from public, anon, authenticated;
drop trigger if exists immobilier_notification_logement_actif
  on public.immobilier_notifications;
create trigger immobilier_notification_logement_actif
  before insert on public.immobilier_notifications
  for each row execute function app_private.notification_logement_actif();

create or replace function app_private.verifier_contrat_logement_actif()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_archive boolean;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
  else
    new.created_at := old.created_at;
    new.proprietaire_id := old.proprietaire_id;
  end if;
  if tg_op = 'INSERT' or new.logement_id is distinct from old.logement_id then
    select archive into v_archive from public.immobilier_logements
    where id = new.logement_id and proprietaire_id = new.proprietaire_id;
    if not found or v_archive then
      raise exception using errcode = '23514',
        message = 'Impossible de créer un contrat sur un logement désactivé.';
    end if;
  end if;
  if new.date_fin < v_today then
    new.statut := 'TERMINE';
  elsif tg_op = 'UPDATE' and old.date_fin < v_today and new.date_fin >= v_today
      and old.statut = 'TERMINE' then
    new.statut := 'ACTIF';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_contrat_logement_actif()
  from public, anon, authenticated;
drop trigger if exists immobilier_contrat_logement_actif on public.immobilier_contrats;
create trigger immobilier_contrat_logement_actif
  before insert or update on public.immobilier_contrats
  for each row execute function app_private.verifier_contrat_logement_actif();

create or replace function app_private.proteger_contrat_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() = 'PROPRIETAIRE'
      and now() > old.created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Le délai de modification du contrat est de 24 heures. Contactez l’administrateur.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_contrat_immobilier()
  from public, anon, authenticated;
drop trigger if exists immobilier_contrat_fenetre_modification
  on public.immobilier_contrats;
create trigger immobilier_contrat_fenetre_modification
  before update on public.immobilier_contrats
  for each row execute function app_private.proteger_contrat_immobilier();

create or replace function public.changer_statut_logement_immobilier(
  p_logement_id uuid,
  p_action text,
  p_motif text default null,
  p_prochaine_echeance date default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_archive boolean;
  v_deleted_at timestamptz;
  v_disabled_at timestamptz;
  v_history_id uuid;
  v_active_contract boolean;
  v_first_due date;
  v_delta integer;
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_contract record;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Action réservée au propriétaire et à l’administrateur.';
  end if;
  select l.proprietaire_id, l.archive, l.supprime_le
    into v_owner, v_archive, v_deleted_at
  from public.immobilier_logements l where l.id = p_logement_id for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Logement inaccessible.';
  end if;

  if p_action = 'DESACTIVER' then
    if v_archive then
      raise exception using errcode = '22023', message = 'Ce logement est déjà désactivé.';
    end if;
    if nullif(btrim(p_motif), '') is null then
      raise exception using errcode = '22023', message = 'Le motif de désactivation est obligatoire.';
    end if;
    insert into public.immobilier_periodes_desactivation (
      proprietaire_id, logement_id, desactive_le, desactive_par, motif
    ) values (v_owner, p_logement_id, now(), v_employee, btrim(p_motif));
    update public.immobilier_logements set
      archive = true, desactive_le = now(), desactive_par = v_employee,
      motif_desactivation = btrim(p_motif), updated_at = now()
    where id = p_logement_id and proprietaire_id = v_owner;
    update public.immobilier_notifications n set suspendue = true
    where n.proprietaire_id = v_owner and (
      (n.type_cible = 'ECHEANCE' and exists (
        select 1 from public.immobilier_echeances e
        where e.id = n.cible_id and e.logement_id = p_logement_id
      )) or (n.type_cible = 'FACTURE' and exists (
        select 1 from public.immobilier_factures f
        where f.id = n.cible_id and f.logement_id = p_logement_id
      )) or (n.type_cible = 'CONTRAT' and exists (
        select 1 from public.immobilier_contrats c
        where c.id = n.cible_id and c.logement_id = p_logement_id
      ))
    );
    return;
  elsif p_action <> 'REACTIVER' then
    raise exception using errcode = '22023', message = 'Action de logement invalide.';
  end if;

  if not v_archive then
    raise exception using errcode = '22023', message = 'Ce logement est déjà actif.';
  end if;
  if v_deleted_at is not null then
    raise exception using errcode = '22023',
      message = 'Un logement supprimé ne peut pas être réactivé.';
  end if;
  select d.id, d.desactive_le into v_history_id, v_disabled_at
  from public.immobilier_periodes_desactivation d
  where d.logement_id = p_logement_id and d.proprietaire_id = v_owner
    and d.reactive_le is null
  order by d.desactive_le desc limit 1 for update;
  select exists (
    select 1 from public.immobilier_contrats c
    where c.logement_id = p_logement_id and c.proprietaire_id = v_owner
      and c.statut = 'ACTIF' and c.date_debut <= v_today and c.date_fin >= v_today
      and c.archive is false
  ) into v_active_contract;
  if v_active_contract and (p_prochaine_echeance is null or p_prochaine_echeance < v_today) then
    raise exception using errcode = '22023',
      message = 'Choisissez une prochaine date de paiement égale ou postérieure à aujourd’hui.';
  end if;

  if v_active_contract then
    for v_contract in
      select c.id from public.immobilier_contrats c
      where c.logement_id = p_logement_id and c.proprietaire_id = v_owner
        and c.statut = 'ACTIF' and c.date_debut <= v_today and c.date_fin >= v_today
        and c.archive is false
    loop
      select min(e.date_limite) into v_first_due
      from public.immobilier_echeances e
      where e.contrat_id = v_contract.id
        and v_disabled_at is not null
        and e.date_limite >= (v_disabled_at at time zone 'Africa/Douala')::date;
      if v_first_due is not null then
        v_delta := p_prochaine_echeance - v_first_due;
        update public.immobilier_echeances e set
          periode_debut = e.periode_debut + v_delta,
          periode_fin = e.periode_fin + v_delta,
          date_limite = e.date_limite + v_delta,
          updated_at = now()
        where e.contrat_id = v_contract.id
          and e.date_limite >= (v_disabled_at at time zone 'Africa/Douala')::date;
      end if;
    end loop;
  end if;

  if v_history_id is not null then
    update public.immobilier_periodes_desactivation set
      reactive_le = now(), reactive_par = v_employee,
      prochaine_echeance = case when v_active_contract then p_prochaine_echeance else null end
    where id = v_history_id;
  end if;
  update public.immobilier_logements set
    archive = false,
    statut = case when v_active_contract then 'OCCUPE' else 'DISPONIBLE' end,
    desactive_le = null, desactive_par = null, motif_desactivation = null,
    updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  update public.immobilier_notifications n set suspendue = false
  where n.proprietaire_id = v_owner and (
    (n.type_cible = 'ECHEANCE' and exists (
      select 1 from public.immobilier_echeances e
      where e.id = n.cible_id and e.logement_id = p_logement_id
    )) or (n.type_cible = 'FACTURE' and exists (
      select 1 from public.immobilier_factures f
      where f.id = n.cible_id and f.logement_id = p_logement_id
    )) or (n.type_cible = 'CONTRAT' and exists (
      select 1 from public.immobilier_contrats c
      where c.id = n.cible_id and c.logement_id = p_logement_id
    ))
  );
end
$function$;
revoke all on function public.changer_statut_logement_immobilier(uuid, text, text, date)
  from public, anon;
grant execute on function public.changer_statut_logement_immobilier(uuid, text, text, date)
  to authenticated;

create or replace view public.immobilier_v_echeances
with (security_invoker = true)
as
select e.id, e.proprietaire_id, e.contrat_id, e.locataire_id, e.logement_id,
  e.periode_debut, e.periode_fin, e.date_limite, e.montant_attendu,
  coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye,
  greatest(e.montant_attendu - coalesce(sum(
    case p.sens when 'ENTREE' then p.montant else -p.montant end
  ), 0), 0)::bigint as montant_restant,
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
    when e.montant_attendu <= coalesce(sum(
      case p.sens when 'ENTREE' then p.montant else -p.montant end
    ), 0) then 'PAYEE'
    when l.archive then 'SUSPENDUE'
    when e.date_limite < (now() at time zone 'Africa/Douala')::date then 'RETARD'
    when c.frequence <> 'TOTALITE'
      and e.date_limite <= (now() at time zone 'Africa/Douala')::date + 7
      then 'A_ECHEANCE'
    when coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0) > 0
      then 'PARTIELLE'
    else 'A_VENIR'
  end as statut,
  e.created_at, e.updated_at, l.archive as logement_desactive,
  c.archive as contrat_supprime
from public.immobilier_echeances e
join public.immobilier_logements l on l.id = e.logement_id
  and l.proprietaire_id = e.proprietaire_id
join public.immobilier_contrats c on c.id = e.contrat_id
  and c.proprietaire_id = e.proprietaire_id
left join public.immobilier_paiements p
  on p.echeance_id = e.id and p.proprietaire_id = e.proprietaire_id
group by e.id, l.archive, c.archive, c.frequence;

create or replace function public.generer_echeances_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_proprietaire uuid := p_proprietaire_id;
  v_aujourd_hui date := (now() at time zone 'Africa/Douala')::date;
  v_nombre integer;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_proprietaire is null then
    v_proprietaire := v_employe;
  end if;
  if v_proprietaire is null
    or not app_private.immobilier_autorise_proprietaire(v_proprietaire) then
    raise exception using errcode = '42501', message = 'Module immobilier désactivé.';
  end if;
  insert into public.immobilier_echeances (
    proprietaire_id, contrat_id, locataire_id, logement_id,
    periode_debut, periode_fin, date_limite, montant_attendu
  )
  select c.proprietaire_id, c.id, c.locataire_id, c.logement_id,
    case when c.frequence = 'TOTALITE' then c.date_debut else serie.date_debut::date end,
    case when c.frequence = 'TOTALITE' then c.date_fin
      else (serie.date_debut::date + make_interval(months => serie_info.intervalle_mois)
        - interval '1 day')::date end,
    serie.date_debut::date,
    case when c.frequence = 'TOTALITE' then c.loyer_mensuel * reprise.mois_contrat
      else c.loyer_mensuel * serie_info.intervalle_mois end
  from public.immobilier_contrats c
  join public.immobilier_logements g on g.id = c.logement_id
    and g.proprietaire_id = c.proprietaire_id and g.archive is false
  cross join lateral (
    select coalesce((
      select d.prochaine_echeance
      from public.immobilier_periodes_desactivation d
      where d.logement_id = c.logement_id
        and d.proprietaire_id = c.proprietaire_id
        and d.reactive_le is not null and d.prochaine_echeance is not null
      order by d.reactive_le desc limit 1
    ), case when c.frequence = 'TOTALITE' then c.date_fin else c.premiere_echeance end)
      as premiere_echeance,
      greatest(
        extract(year from age(c.date_fin + 1, c.date_debut))::integer * 12
        + extract(month from age(c.date_fin + 1, c.date_debut))::integer
        + case when extract(day from age(c.date_fin + 1, c.date_debut)) > 0 then 1 else 0 end,
        1
      ) as mois_contrat
  ) reprise
  cross join lateral generate_series(
    reprise.premiere_echeance::timestamp,
    case when c.frequence = 'TOTALITE' then reprise.premiere_echeance::timestamp
      else least(coalesce(c.date_fin, v_aujourd_hui + interval '18 months'),
        v_aujourd_hui + interval '18 months')::timestamp end,
    make_interval(months => case c.frequence
      when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3 when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12 when 'PERSONNALISEE' then c.intervalle_mois else 1 end)
  ) as serie(date_debut)
  cross join lateral (
    select case c.frequence
      when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3 when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12 when 'PERSONNALISEE' then c.intervalle_mois else 1 end
      as intervalle_mois
  ) as serie_info
  where c.proprietaire_id = v_proprietaire and c.statut = 'ACTIF'
    and c.archive is false
    and reprise.premiere_echeance <= coalesce(c.date_fin, v_aujourd_hui + interval '18 months')
    and not exists (
      select 1 from public.immobilier_periodes_desactivation d
      where d.logement_id = c.logement_id
        and d.proprietaire_id = c.proprietaire_id
        and serie.date_debut::date >= (d.desactive_le at time zone 'Africa/Douala')::date
        and serie.date_debut::date < coalesce(
          (d.reactive_le at time zone 'Africa/Douala')::date,
          v_aujourd_hui + 1
        )
    )
  on conflict (contrat_id, periode_debut) do nothing;
  get diagnostics v_nombre = row_count;
  return v_nombre;
end
$function$;
revoke all on function public.generer_echeances_immobilier(uuid) from public, anon;
grant execute on function public.generer_echeances_immobilier(uuid) to authenticated;

drop function if exists app_private.generer_notifications_immobilier();
create or replace function app_private.generer_notifications_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_count integer := 0;
  v_rows integer := 0;
begin
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select e.proprietaire_id,
    case when e.date_limite < v_today then 'RETARD_7J'
      when e.date_limite = v_today then 'ECHEANCE_AUJOURDHUI'
      else 'ECHEANCE_7J' end,
    'ECHEANCE', e.id,
    case when e.date_limite < v_today then v_today else e.date_limite end,
    case when e.date_limite < v_today then 'Loyer en retard'
      when e.date_limite = v_today then 'Loyer à échéance aujourd’hui'
      else 'Échéance de loyer à venir' end,
    case when e.date_limite < v_today then
      format('Bonjour %s, votre échéance de loyer de %s FCFA est en retard depuis le %s, merci de régulariser auprès de Divina LLC.',
        l.prenom, e.montant_attendu, e.date_limite)
    else
      format('Bonjour %s, votre échéance de loyer de %s FCFA est prévue le %s, merci de contacter Divina LLC pour le règlement.',
        l.prenom, e.montant_attendu, e.date_limite)
    end
  from public.immobilier_echeances e
  join public.immobilier_logements g on g.id = e.logement_id
    and g.proprietaire_id = e.proprietaire_id and g.archive is false
  join public.immobilier_contrats c on c.id = e.contrat_id
    and c.proprietaire_id = e.proprietaire_id and c.archive is false
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = e.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = e.locataire_id
    and l.proprietaire_id = e.proprietaire_id
  where (p_proprietaire_id is null or e.proprietaire_id = p_proprietaire_id)
    and (e.date_limite between v_today and v_today + 7
      or (e.date_limite < v_today and mod(v_today - e.date_limite, 7) = 0))
    and (c.frequence <> 'TOTALITE' or e.date_limite <= v_today)
    and not exists (
      select 1 from public.immobilier_paiements p
      where p.echeance_id = e.id and p.proprietaire_id = e.proprietaire_id
      group by p.echeance_id
      having sum(case p.sens when 'ENTREE' then p.montant else -p.montant end)
        >= e.montant_attendu
    )
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible) do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select f.proprietaire_id,
    case when f.date_limite < v_today then 'FACTURE_RETARD_7J'
      when f.date_limite = v_today then 'FACTURE_ECHEANCE_AUJOURDHUI'
      else 'FACTURE_ECHEANCE_7J' end,
    'FACTURE', f.id,
    case when f.date_limite < v_today then v_today else f.date_limite end,
    case when f.date_limite < v_today then 'Facture locataire en retard'
      when f.date_limite = v_today then 'Facture locataire à régler aujourd’hui'
      else 'Facture locataire à venir' end,
    case when f.date_limite < v_today then
      format('Bonjour %s, votre facture « %s » de %s FCFA est en retard depuis le %s, merci de régulariser auprès de Divina LLC.',
        l.prenom, f.libelle, v.montant_restant, f.date_limite)
    else
      format('Bonjour %s, votre facture « %s » de %s FCFA est à régler le %s, merci de contacter Divina LLC.',
        l.prenom, f.libelle, v.montant_restant, f.date_limite)
    end
  from public.immobilier_factures f
  join public.immobilier_v_factures v on v.id = f.id
    and v.proprietaire_id = f.proprietaire_id
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = f.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = f.locataire_id
    and l.proprietaire_id = f.proprietaire_id and l.archive is false
  join public.immobilier_logements g on g.id = f.logement_id
    and g.proprietaire_id = f.proprietaire_id and g.archive is false
  where (p_proprietaire_id is null or f.proprietaire_id = p_proprietaire_id)
    and v.montant_restant > 0
    and (f.date_limite between v_today and v_today + 7
      or (f.date_limite < v_today and mod(v_today - f.date_limite, 7) = 0))
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible) do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select c.proprietaire_id, 'CONTRAT_30J', 'CONTRAT', c.id, c.date_fin,
    'Contrat à renouveler',
    format('Bonjour %s, votre contrat se termine le %s, merci de contacter Divina LLC pour organiser la suite.', l.prenom, c.date_fin)
  from public.immobilier_contrats c
  join public.immobilier_logements g on g.id = c.logement_id
    and g.proprietaire_id = c.proprietaire_id and g.archive is false
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = c.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = c.locataire_id
    and l.proprietaire_id = c.proprietaire_id
  where (p_proprietaire_id is null or c.proprietaire_id = p_proprietaire_id)
    and c.statut = 'ACTIF' and c.archive is false
    and c.frequence <> 'TOTALITE'
    and c.date_fin between v_today and v_today + 30
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible) do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select c.proprietaire_id, 'CONTRAT_7J', 'CONTRAT', c.id, c.date_fin,
    'Contrat à renouveler cette semaine',
    format('Bonjour %s, votre contrat se termine le %s dans moins d’une semaine, merci de contacter Divina LLC.', l.prenom, c.date_fin)
  from public.immobilier_contrats c
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = c.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = c.locataire_id
    and l.proprietaire_id = c.proprietaire_id and l.archive is false
  join public.immobilier_logements g on g.id = c.logement_id
    and g.proprietaire_id = c.proprietaire_id and g.archive is false
  where (p_proprietaire_id is null or c.proprietaire_id = p_proprietaire_id)
    and c.statut = 'ACTIF' and c.archive is false
    and c.date_fin between v_today and v_today + 6
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible) do nothing;
  get diagnostics v_rows = row_count;
  return v_count + v_rows;
end
$function$;
revoke all on function app_private.generer_notifications_immobilier(uuid)
  from public, anon, authenticated;

create table if not exists public.immobilier_notifications_lectures (
  notification_id uuid not null references public.immobilier_notifications(id)
    on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  lue_le timestamptz not null default now(),
  primary key (notification_id, employe_id)
);
alter table public.immobilier_notifications_lectures enable row level security;
revoke all on public.immobilier_notifications_lectures
  from public, anon, authenticated;

create or replace function public.actualiser_notifications_immobilier(
  p_proprietaire_id uuid
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or p_proprietaire_id is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Accès au module immobilier refusé.';
  end if;
  return app_private.generer_notifications_immobilier(p_proprietaire_id);
end
$function$;
revoke all on function public.actualiser_notifications_immobilier(uuid)
  from public, anon;
grant execute on function public.actualiser_notifications_immobilier(uuid)
  to authenticated;

create or replace function public.immobilier_notifications_locataire(
  p_locataire_id uuid
)
returns table (
  id uuid,
  proprietaire_id uuid,
  locataire_id uuid,
  evenement text,
  type_cible text,
  cible_id uuid,
  date_cible date,
  titre text,
  message text,
  created_at timestamptz,
  lue_le timestamptz,
  telephone text,
  whatsapp text
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or p_locataire_id is null then
    raise exception using errcode = '42501', message = 'Profil locataire requis.';
  end if;
  return query
  select n.id, n.proprietaire_id, l.id, n.evenement, n.type_cible,
    n.cible_id, n.date_cible, n.titre, n.message, n.created_at,
    lecture.lue_le, l.telephone, l.whatsapp
  from public.immobilier_notifications n
  left join public.immobilier_echeances e
    on n.type_cible = 'ECHEANCE' and e.id = n.cible_id
      and e.proprietaire_id = n.proprietaire_id
  left join public.immobilier_factures f
    on n.type_cible = 'FACTURE' and f.id = n.cible_id
      and f.proprietaire_id = n.proprietaire_id
  left join public.immobilier_contrats c
    on n.type_cible = 'CONTRAT' and c.id = n.cible_id
      and c.proprietaire_id = n.proprietaire_id
  join public.immobilier_locataires l
    on l.id = coalesce(e.locataire_id, f.locataire_id, c.locataire_id)
    and l.proprietaire_id = n.proprietaire_id
  left join public.immobilier_notifications_lectures lecture
    on lecture.notification_id = n.id
    and lecture.employe_id = public.current_employe_id()
  where l.id = p_locataire_id and n.suspendue is false
    and app_private.immobilier_autorise_proprietaire(n.proprietaire_id)
  order by n.date_cible desc, n.created_at desc;
end
$function$;
revoke all on function public.immobilier_notifications_locataire(uuid)
  from public, anon;
grant execute on function public.immobilier_notifications_locataire(uuid)
  to authenticated;

create or replace function public.marquer_notification_immobilier_lue(
  p_notification_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
begin
  if auth.uid() is null or v_employee is null then
    raise exception using errcode = '42501', message = 'Profil employé requis.';
  end if;
  select n.proprietaire_id into v_owner
  from public.immobilier_notifications n where n.id = p_notification_id;
  if not found or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;
  insert into public.immobilier_notifications_lectures (
    notification_id, employe_id, lue_le
  ) values (p_notification_id, v_employee, now())
  on conflict (notification_id, employe_id) do update
    set lue_le = excluded.lue_le;
end
$function$;
revoke all on function public.marquer_notification_immobilier_lue(uuid)
  from public, anon;
grant execute on function public.marquer_notification_immobilier_lue(uuid)
  to authenticated;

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
  p_index_electricite numeric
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
begin
  if auth.uid() is null or v_owner is null
    or v_role not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  if p_logement_id is null or nullif(btrim(p_prenom), '') is null
    or nullif(btrim(p_nom), '') is null or p_date_entree is null
    or p_montant_caution is null or p_montant_caution < 0 then
    raise exception using errcode = '22023',
      message = 'Identité du locataire et caution invalides.';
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
    montant_caution, date_entree, cree_par
  ) values (
    v_owner, p_logement_id, btrim(p_prenom), btrim(p_nom),
    coalesce(btrim(p_telephone), ''), coalesce(btrim(p_whatsapp), ''),
    coalesce(btrim(p_email), ''), p_montant_caution, p_date_entree, v_employee
  ) returning id into v_tenant;
  v_contract := public.creer_contrat_immobilier_avec_versement(
    v_owner, v_tenant, p_logement_id, p_date_entree, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    p_montant_verse, p_date_versement, p_mode_paiement,
    p_reference_versement, p_index_eau, p_index_electricite,
    coalesce(p_versement_confirme, false)
  );
  update public.immobilier_logements set statut = 'OCCUPE', updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  return v_tenant;
end
$function$;
revoke all on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric
) from public, anon;
grant execute on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric
) to authenticated;

create or replace view public.immobilier_v_contrats_resume
with (security_invoker = true)
as
select c.*,
  totals.montant_total_attendu::bigint as montant_total_attendu,
  coalesce(paiements.montant_verse, 0)::bigint as montant_verse,
  greatest(
    totals.montant_total_attendu - coalesce(paiements.montant_verse, 0),
    0
  )::bigint as montant_restant
from public.immobilier_contrats c
cross join lateral (
  select case when c.frequence = 'TOTALITE' then
      c.loyer_mensuel * greatest(
        extract(year from age(c.date_fin + 1, c.date_debut))::integer * 12
        + extract(month from age(c.date_fin + 1, c.date_debut))::integer
        + case when extract(day from age(c.date_fin + 1, c.date_debut)) > 0
          then 1 else 0 end,
        1
      )
    else
      (select count(*) * c.loyer_mensuel * case c.frequence
        when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
        when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
        when 'PERSONNALISEE' then c.intervalle_mois else 1
      end from generate_series(
        c.premiere_echeance::timestamp, c.date_fin::timestamp,
        make_interval(months => case c.frequence
          when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
          when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
          when 'PERSONNALISEE' then c.intervalle_mois else 1
        end)
      ))
    end as montant_total_attendu
) totals
left join lateral (
  select sum(case p.sens when 'ENTREE' then p.montant else -p.montant end)::bigint
    as montant_verse
  from public.immobilier_echeances e
  join public.immobilier_paiements p on p.echeance_id = e.id
    and p.proprietaire_id = e.proprietaire_id
  where e.contrat_id = c.id and e.proprietaire_id = c.proprietaire_id
) paiements on true;
revoke all on public.immobilier_v_contrats_resume from public, anon;
grant select on public.immobilier_v_contrats_resume to authenticated;

create or replace function public.creer_contrat_immobilier_avec_versement(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_logement_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_versement_confirme boolean
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_intervalle integer;
  v_mois_contrat integer;
  v_contract uuid;
  v_total bigint;
  v_rest bigint;
  v_part bigint;
  v_due record;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Action réservée au propriétaire et à l’administrateur.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then
    v_owner := v_employee;
  end if;
  if v_owner is null or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;
  v_mois_contrat := greatest(
    extract(year from age(p_date_fin + 1, p_date_debut))::integer * 12
    + extract(month from age(p_date_fin + 1, p_date_debut))::integer
    + case when extract(day from age(p_date_fin + 1, p_date_debut)) > 0
      then 1 else 0 end,
    1
  );
  v_intervalle := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_mois_contrat else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    )
    or p_date_debut is null or p_date_fin is null
    or p_premiere_echeance is null or p_date_versement is null
    or p_date_fin < p_date_debut
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < p_date_debut or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin)
    or p_loyer_mensuel is null or p_loyer_mensuel <= 0
    or p_montant_caution is null or p_montant_caution < 0
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_montant_verse is null or p_montant_verse < 0
    or (coalesce(p_versement_confirme, false)
      and p_montant_verse < p_loyer_mensuel * v_intervalle) then
    raise exception using errcode = '22023',
      message = 'Dates ou montants invalides. Le versement initial doit couvrir la séquence choisie.';
  end if;
  if not exists (
    select 1 from public.immobilier_logements g
    where g.id = p_logement_id and g.proprietaire_id = v_owner and g.archive is false
  ) or not exists (
    select 1 from public.immobilier_locataires l
    where l.id = p_locataire_id and l.proprietaire_id = v_owner
      and l.logement_id = p_logement_id and l.archive is false
  ) then
    raise exception using errcode = '23503', message = 'Locataire ou logement actif introuvable.';
  end if;

  insert into public.immobilier_contrats (
    proprietaire_id, locataire_id, logement_id, date_debut, date_fin,
    premiere_echeance, loyer_mensuel, montant_caution, frequence,
    index_eau, index_electricite, versement_initial_annonce,
    date_versement_initial, versement_initial_confirme, statut
  ) values (
    v_owner, p_locataire_id, p_logement_id, p_date_debut, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    p_index_eau, p_index_electricite, p_montant_verse, p_date_versement,
    coalesce(p_versement_confirme, false),
    case when p_date_fin < v_today then 'TERMINE' else 'ACTIF' end
  ) returning id into v_contract;

  if p_frequence = 'TOTALITE' then
    insert into public.immobilier_echeances (
      proprietaire_id, contrat_id, locataire_id, logement_id,
      periode_debut, periode_fin, date_limite, montant_attendu
    ) values (
      v_owner, v_contract, p_locataire_id, p_logement_id,
      p_date_debut, p_date_fin, p_date_fin, p_loyer_mensuel * v_mois_contrat
    );
  else
    insert into public.immobilier_echeances (
      proprietaire_id, contrat_id, locataire_id, logement_id,
      periode_debut, periode_fin, date_limite, montant_attendu
    )
    select v_owner, v_contract, p_locataire_id, p_logement_id,
      s.periode::date,
      (s.periode::date + make_interval(months => v_intervalle) - interval '1 day')::date,
      s.periode::date, p_loyer_mensuel * v_intervalle
    from generate_series(
      p_premiere_echeance::timestamp, p_date_fin::timestamp,
      make_interval(months => v_intervalle)
    ) s(periode);
  end if;
  select coalesce(sum(e.montant_attendu), 0)::bigint into v_total
  from public.immobilier_echeances e where e.contrat_id = v_contract;
  if coalesce(p_versement_confirme, false) and p_montant_verse > v_total then
    raise exception using errcode = '22023',
      message = 'Le versement dépasse le montant total attendu du contrat.';
  end if;
  v_rest := case when coalesce(p_versement_confirme, false)
    then p_montant_verse else 0 end;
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
  if v_rest > 0 then
    raise exception using errcode = '22023',
      message = 'Le versement ne peut pas être réparti sur les échéances du contrat.';
  end if;
  return v_contract;
end
$function$;
revoke all on function public.creer_contrat_immobilier_avec_versement(
  uuid, uuid, uuid, date, date, date, bigint, bigint, text, bigint, date,
  text, text, numeric, numeric, boolean
) from public, anon;
grant execute on function public.creer_contrat_immobilier_avec_versement(
  uuid, uuid, uuid, date, date, date, bigint, bigint, text, bigint, date,
  text, text, numeric, numeric, boolean
) to authenticated;

create or replace function public.supprimer_contrat_immobilier(p_contrat_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_created_at timestamptz;
  v_archive boolean;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Action réservée au propriétaire et à l’administrateur.';
  end if;
  select c.proprietaire_id, c.created_at, c.archive
    into v_owner, v_created_at, v_archive
  from public.immobilier_contrats c where c.id = p_contrat_id for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if v_archive then
    raise exception using errcode = '22023', message = 'Ce contrat est déjà supprimé.';
  end if;
  if v_role = 'PROPRIETAIRE' and now() > v_created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Le délai de 24 heures est dépassé. Seul l’administrateur peut supprimer ce contrat.';
  end if;
  update public.immobilier_contrats set
    archive = true, supprime_le = now(), supprime_par = v_employee,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_contrat_immobilier(uuid) from public, anon;
grant execute on function public.supprimer_contrat_immobilier(uuid) to authenticated;

create or replace function public.immobilier_resume_gestionnaire()
returns table (
  proprietaire_id uuid,
  locataire_id uuid,
  locataire text,
  immeuble text,
  logement text,
  statut text,
  jours_retard integer,
  prochaine_echeance date
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au gestionnaire.';
  end if;
  return query
  select l.proprietaire_id, l.id, concat_ws(' ', l.prenom, l.nom),
    i.nom, g.reference,
    case when s.jours_retard > 0 then 'RETARD' else 'EN_REGLE' end,
    coalesce(s.jours_retard, 0)::integer, s.prochaine
  from public.immobilier_locataires l
  join public.immobilier_logements g on g.id = l.logement_id
    and g.proprietaire_id = l.proprietaire_id and g.archive is false
  join public.immobilier_immeubles i on i.id = g.immeuble_id
    and i.proprietaire_id = g.proprietaire_id
  left join lateral (
    select max(v.date_limite) filter (where v.date_limite >=
        (now() at time zone 'Africa/Douala')::date) as prochaine,
      max(v.jours_retard) filter (where v.montant_restant > 0) as jours_retard
    from public.immobilier_v_echeances v
    where v.proprietaire_id = l.proprietaire_id
      and v.locataire_id = l.id and v.logement_desactive is false
      and v.contrat_supprime is false
  ) s on true
  where l.archive is false
    and app_private.immobilier_autorise_proprietaire(l.proprietaire_id)
  order by (s.jours_retard > 0) desc, s.jours_retard desc nulls last, l.nom, l.prenom;
end
$function$;
revoke all on function public.immobilier_resume_gestionnaire()
  from public, anon;
grant execute on function public.immobilier_resume_gestionnaire()
  to authenticated;

create table if not exists public.immobilier_acces_gestionnaires (
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  gestionnaire_id uuid not null references public.employes(id) on delete cascade,
  actif boolean not null default false,
  modifie_par uuid references public.employes(id) on delete set null,
  updated_at timestamptz not null default now(),
  primary key (proprietaire_id, gestionnaire_id),
  check (proprietaire_id <> gestionnaire_id)
);
alter table public.immobilier_acces_gestionnaires enable row level security;
revoke all on public.immobilier_acces_gestionnaires from public, anon, authenticated;

-- Les actifs immobiliers sont partagés entre les propriétaires d'un même groupe.
create or replace function app_private.immobilier_autorise_proprietaire(
  p_proprietaire_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null and (
    exists (select 1 from public.employes e
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'ADMINISTRATEUR')
    or exists (
      select 1
      from public.employes owner_profile
      join public.immobilier_acces_proprietaires access
        on access.proprietaire_id = owner_profile.id and access.actif
      join public.employes current_profile
        on current_profile.auth_user_id = auth.uid() and current_profile.actif
        and current_profile.role in ('PROPRIETAIRE','GESTIONNAIRE')
      where owner_profile.id = p_proprietaire_id
        and owner_profile.role = 'PROPRIETAIRE' and owner_profile.actif
        and current_profile.groupe_id is not null
        and (
          current_profile.role = 'PROPRIETAIRE'
          or exists (
            select 1 from public.immobilier_acces_gestionnaires manager_access
            where manager_access.proprietaire_id = owner_profile.id
              and manager_access.gestionnaire_id = current_profile.id
              and manager_access.actif
          )
        )
        and (
          owner_profile.groupe_id = current_profile.groupe_id
          or exists (select 1 from public.immobilier_immeubles i
            where i.proprietaire_id = p_proprietaire_id
              and i.groupe_id = current_profile.groupe_id)
          or exists (select 1 from public.immobilier_logements l
            where l.proprietaire_id = p_proprietaire_id
              and l.groupe_id = current_profile.groupe_id)
        )
    )
  )
$function$;

create or replace function app_private.immobilier_peut_gerer(
  p_proprietaire_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null and (
    exists (select 1 from public.employes e
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'ADMINISTRATEUR')
    or exists (
      select 1
      from public.employes owner_profile
      join public.immobilier_acces_proprietaires access
        on access.proprietaire_id = owner_profile.id and access.actif
      join public.employes current_profile
        on current_profile.auth_user_id = auth.uid() and current_profile.actif
        and current_profile.role = 'PROPRIETAIRE'
      where owner_profile.id = p_proprietaire_id
        and owner_profile.role = 'PROPRIETAIRE' and owner_profile.actif
        and current_profile.groupe_id is not null
        and (
          owner_profile.groupe_id = current_profile.groupe_id
          or exists (select 1 from public.immobilier_immeubles i
            where i.proprietaire_id = p_proprietaire_id
              and i.groupe_id = current_profile.groupe_id)
          or exists (select 1 from public.immobilier_logements l
            where l.proprietaire_id = p_proprietaire_id
              and l.groupe_id = current_profile.groupe_id)
        )
    )
  )
$function$;
revoke all on function app_private.immobilier_autorise_proprietaire(uuid),
  app_private.immobilier_peut_gerer(uuid) from public, anon;
grant execute on function app_private.immobilier_autorise_proprietaire(uuid),
  app_private.immobilier_peut_gerer(uuid) to authenticated;

create or replace function public.immobilier_proprietaires_accessibles()
returns table (
  proprietaire_id uuid, nom text, actif_module boolean, groupe_id uuid
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_groupe uuid := app_private.mon_groupe();
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('ADMINISTRATEUR','PROPRIETAIRE','GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Accès immobilier requis.';
  end if;
  return query
  select e.id, concat_ws(' ', e.prenom, e.nom), coalesce(a.actif, false),
    coalesce(v_groupe, e.groupe_id)
  from public.employes e
  left join public.immobilier_acces_proprietaires a on a.proprietaire_id = e.id
  where e.role = 'PROPRIETAIRE' and e.actif and coalesce(a.actif, false)
    and (
      v_role = 'ADMINISTRATEUR'
      or (v_groupe is not null and (
        e.groupe_id = v_groupe
        or exists (select 1 from public.immobilier_immeubles i
          where i.proprietaire_id = e.id and i.groupe_id = v_groupe)
        or exists (select 1 from public.immobilier_logements l
          where l.proprietaire_id = e.id and l.groupe_id = v_groupe)
      ))
    )
    and (
      v_role <> 'GESTIONNAIRE'
      or exists (
        select 1 from public.immobilier_acces_gestionnaires manager_access
        where manager_access.proprietaire_id = e.id
          and manager_access.gestionnaire_id = public.current_employe_id()
          and manager_access.actif
      )
    )
  order by e.prenom, e.nom;
end
$function$;
revoke all on function public.immobilier_proprietaires_accessibles()
  from public, anon;
grant execute on function public.immobilier_proprietaires_accessibles()
  to authenticated;

create or replace function public.immobilier_gestionnaires_accessibles()
returns table (
  gestionnaire_id uuid,
  prenom text,
  nom text,
  email text,
  actif boolean
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_owner uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_groupe uuid;
begin
  if auth.uid() is null or v_role <> 'PROPRIETAIRE' or v_owner is null then
    raise exception using errcode = '42501',
      message = 'La gestion des accès immobiliers est réservée au propriétaire.';
  end if;
  select e.groupe_id into v_groupe
  from public.employes e
  where e.id = v_owner and e.actif and e.role = 'PROPRIETAIRE';
  return query
  select manager.id, manager.prenom, manager.nom, manager.email,
    coalesce(access.actif, false)
  from public.employes manager
  left join public.immobilier_acces_gestionnaires access
    on access.proprietaire_id = v_owner
    and access.gestionnaire_id = manager.id
  where manager.role = 'GESTIONNAIRE'
    and manager.actif
    and v_groupe is not null
    and manager.groupe_id = v_groupe
  order by manager.prenom, manager.nom;
end
$function$;
revoke all on function public.immobilier_gestionnaires_accessibles()
  from public, anon;
grant execute on function public.immobilier_gestionnaires_accessibles()
  to authenticated;

create or replace function public.definir_acces_immobilier_gestionnaire(
  p_gestionnaire_id uuid,
  p_actif boolean
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_owner_group uuid;
begin
  if auth.uid() is null or v_role <> 'PROPRIETAIRE' or v_owner is null then
    raise exception using errcode = '42501',
      message = 'La gestion des accès immobiliers est réservée au propriétaire.';
  end if;
  select e.groupe_id into v_owner_group
  from public.employes e
  where e.id = v_owner and e.actif and e.role = 'PROPRIETAIRE';
  if p_gestionnaire_id is null or p_actif is null or v_owner_group is null
    or not exists (
      select 1 from public.employes manager
      where manager.id = p_gestionnaire_id
        and manager.role = 'GESTIONNAIRE' and manager.actif
        and manager.groupe_id = v_owner_group
    ) then
    raise exception using errcode = '22023',
      message = 'Gestionnaire actif du même groupe introuvable.';
  end if;
  insert into public.immobilier_acces_gestionnaires (
    proprietaire_id, gestionnaire_id, actif, modifie_par, updated_at
  ) values (v_owner, p_gestionnaire_id, p_actif, v_owner, now())
  on conflict (proprietaire_id, gestionnaire_id) do update set
    actif = excluded.actif,
    modifie_par = excluded.modifie_par,
    updated_at = excluded.updated_at;
end
$function$;
revoke all on function public.definir_acces_immobilier_gestionnaire(uuid, boolean)
  from public, anon;
grant execute on function public.definir_acces_immobilier_gestionnaire(uuid, boolean)
  to authenticated;

create or replace function public.confirmer_contrat_immobilier(p_contrat_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid;
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_role <> 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seul un propriétaire peut confirmer un contrat.';
  end if;
  select c.proprietaire_id into v_owner
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  update public.immobilier_contrats set
    confirme_par_proprietaire = true,
    confirme_le = coalesce(confirme_le, now()),
    confirme_par = coalesce(confirme_par, v_employee),
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.confirmer_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.confirmer_contrat_immobilier(uuid)
  to authenticated;

create or replace function public.modifier_contrat_immobilier(
  p_contrat_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_index_eau numeric,
  p_index_electricite numeric
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_created_at timestamptz;
  v_confirmed boolean;
  v_intervalle_config integer;
  v_intervalle integer;
  v_months integer;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Modification de contrat refusée.';
  end if;
  select c.proprietaire_id, c.created_at, c.confirme_par_proprietaire,
    c.intervalle_mois
  into v_owner, v_created_at, v_confirmed, v_intervalle_config
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and v_confirmed then
    raise exception using errcode = '42501',
      message = 'Le propriétaire a confirmé ce contrat; le gestionnaire ne peut plus le modifier.';
  end if;
  if v_role = 'PROPRIETAIRE' and now() > v_created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Après 24 heures, seul l’administrateur peut modifier ce contrat.';
  end if;
  if p_date_debut is null or p_date_fin is null
    or p_premiere_echeance is null or p_date_fin < p_date_debut
    or p_loyer_mensuel is null or p_loyer_mensuel <= 0
    or p_montant_caution is null or p_montant_caution < 0
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE',
      'ANNUELLE','PERSONNALISEE','TOTALITE'
    ) then
    raise exception using errcode = '22023', message = 'Informations du contrat invalides.';
  end if;
  if p_frequence = 'TOTALITE' then
    p_premiere_echeance := p_date_fin;
  elsif p_premiere_echeance < p_date_debut or p_premiere_echeance > p_date_fin then
    raise exception using errcode = '22023', message = 'Première échéance invalide.';
  end if;
  v_months := greatest(
    extract(year from age(p_date_fin + 1, p_date_debut))::integer * 12
    + extract(month from age(p_date_fin + 1, p_date_debut))::integer
    + case when extract(day from age(p_date_fin + 1, p_date_debut)) > 0
      then 1 else 0 end,
    1
  );
  v_intervalle := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'PERSONNALISEE' then v_intervalle_config
    when 'TOTALITE' then v_months else 1
  end;
  update public.immobilier_contrats set
    date_debut = p_date_debut, date_fin = p_date_fin,
    premiere_echeance = p_premiere_echeance,
    loyer_mensuel = p_loyer_mensuel, montant_caution = p_montant_caution,
    frequence = p_frequence, index_eau = p_index_eau,
    index_electricite = p_index_electricite,
    confirme_par_proprietaire = false, confirme_le = null, confirme_par = null,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;

  delete from public.immobilier_notifications n
  where n.type_cible = 'ECHEANCE' and exists (
    select 1 from public.immobilier_echeances e
    where e.id = n.cible_id and e.contrat_id = p_contrat_id
      and not exists (select 1 from public.immobilier_paiements p
        where p.echeance_id = e.id)
  );
  delete from public.immobilier_echeances e
  where e.contrat_id = p_contrat_id
    and not exists (select 1 from public.immobilier_paiements p
      where p.echeance_id = e.id);
  if p_frequence = 'TOTALITE' then
    insert into public.immobilier_echeances (
      proprietaire_id, locataire_id, logement_id, contrat_id, periode_debut,
      periode_fin, date_limite, montant_attendu
    ) select c.proprietaire_id, c.locataire_id, c.logement_id, c.id,
      c.date_debut, c.date_fin, c.date_fin, c.loyer_mensuel * v_months
    from public.immobilier_contrats c where c.id = p_contrat_id
    on conflict (contrat_id, periode_debut) do nothing;
  else
    insert into public.immobilier_echeances (
      proprietaire_id, locataire_id, logement_id, contrat_id, periode_debut,
      periode_fin, date_limite, montant_attendu
    )
    select c.proprietaire_id, c.locataire_id, c.logement_id, c.id,
      s.periode::date,
      (s.periode::date + make_interval(months => v_intervalle) - interval '1 day')::date,
      s.periode::date, c.loyer_mensuel * v_intervalle
    from public.immobilier_contrats c
    cross join lateral generate_series(
      c.premiere_echeance::timestamp, c.date_fin::timestamp,
      make_interval(months => v_intervalle)
    ) s(periode)
    where c.id = p_contrat_id
    on conflict (contrat_id, periode_debut) do nothing;
  end if;
end
$function$;
revoke all on function public.modifier_contrat_immobilier(
  uuid, date, date, date, bigint, bigint, text, numeric, numeric
) from public, anon;
grant execute on function public.modifier_contrat_immobilier(
  uuid, date, date, date, bigint, bigint, text, numeric, numeric
) to authenticated;

create or replace function public.supprimer_contrat_immobilier(p_contrat_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_created_at timestamptz;
  v_archive boolean;
  v_confirmed boolean;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Suppression de contrat refusée.';
  end if;
  select c.proprietaire_id, c.created_at, c.archive, c.confirme_par_proprietaire
    into v_owner, v_created_at, v_archive, v_confirmed
  from public.immobilier_contrats c where c.id = p_contrat_id for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if v_archive then
    raise exception using errcode = '22023', message = 'Ce contrat est déjà supprimé.';
  end if;
  if v_role = 'GESTIONNAIRE' and v_confirmed then
    raise exception using errcode = '42501',
      message = 'Le propriétaire a confirmé ce contrat; le gestionnaire ne peut pas le supprimer.';
  end if;
  if v_role = 'PROPRIETAIRE' and now() > v_created_at + interval '24 hours' then
    raise exception using errcode = '42501',
      message = 'Après 24 heures, seul l’administrateur peut supprimer ce contrat.';
  end if;
  update public.immobilier_contrats set
    archive = true, supprime_le = now(), supprime_par = v_employee,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.supprimer_contrat_immobilier(uuid)
  to authenticated;

create or replace function public.modifier_locataire_immobilier(
  p_locataire_id uuid,
  p_prenom text,
  p_nom text,
  p_telephone text,
  p_whatsapp text,
  p_email text,
  p_montant_caution bigint,
  p_date_entree date
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Modification de locataire refusée.';
  end if;
  select l.proprietaire_id into v_owner
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Locataire inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id and c.archive is false
      and c.confirme_par_proprietaire is true
  ) then
    raise exception using errcode = '42501',
      message = 'Un contrat confirmé par le propriétaire empêche la modification par le gestionnaire.';
  end if;
  if nullif(btrim(p_prenom), '') is null or nullif(btrim(p_nom), '') is null
    or p_date_entree is null
    or (v_role <> 'GESTIONNAIRE' and coalesce(p_montant_caution, -1) < 0) then
    raise exception using errcode = '22023', message = 'Informations du locataire invalides.';
  end if;
  update public.immobilier_locataires set
    prenom = btrim(p_prenom), nom = btrim(p_nom),
    telephone = coalesce(btrim(p_telephone), ''),
    whatsapp = coalesce(btrim(p_whatsapp), ''),
    email = coalesce(btrim(p_email), ''),
    montant_caution = case when v_role = 'GESTIONNAIRE'
      then montant_caution else p_montant_caution end,
    date_entree = p_date_entree, updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.modifier_locataire_immobilier(
  uuid, text, text, text, text, text, bigint, date
) from public, anon;
grant execute on function public.modifier_locataire_immobilier(
  uuid, text, text, text, text, text, bigint, date
) to authenticated;

create or replace function public.supprimer_locataire_immobilier(p_locataire_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Suppression de locataire refusée.';
  end if;
  select l.proprietaire_id into v_owner
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Locataire inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id and c.archive is false
      and c.confirme_par_proprietaire is true
  ) then
    raise exception using errcode = '42501',
      message = 'Un contrat confirmé par le propriétaire empêche la suppression par le gestionnaire.';
  end if;
  update public.immobilier_locataires set
    archive = true,
    date_sortie = coalesce(date_sortie, (now() at time zone 'Africa/Douala')::date),
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_locataire_immobilier(uuid)
  from public, anon;
grant execute on function public.supprimer_locataire_immobilier(uuid)
  to authenticated;

create or replace function public.modifier_immeuble_immobilier_admin(
  p_immeuble_id uuid, p_nom text, p_adresse text, p_localisation text
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare v_owner uuid;
begin
  if auth.uid() is null or public.current_employe_role() <> 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'La modification d’un immeuble est réservée à l’administrateur.';
  end if;
  select i.proprietaire_id into v_owner from public.immobilier_immeubles i
  where i.id = p_immeuble_id and i.archive is false for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Immeuble inaccessible.';
  end if;
  if nullif(btrim(p_nom), '') is null then
    raise exception using errcode = '22023', message = 'Le nom de l’immeuble est obligatoire.';
  end if;
  update public.immobilier_immeubles set
    nom = btrim(p_nom), adresse = coalesce(btrim(p_adresse), ''),
    localisation = coalesce(btrim(p_localisation), ''), updated_at = now()
  where id = p_immeuble_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.modifier_immeuble_immobilier_admin(
  uuid, text, text, text
) from public, anon;
grant execute on function public.modifier_immeuble_immobilier_admin(
  uuid, text, text, text
) to authenticated;

create or replace function public.supprimer_immeuble_immobilier_admin(p_immeuble_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or public.current_employe_role() <> 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'La suppression d’un immeuble est réservée à l’administrateur.';
  end if;
  select i.proprietaire_id into v_owner from public.immobilier_immeubles i
  where i.id = p_immeuble_id and i.archive is false for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Immeuble inaccessible.';
  end if;
  insert into public.immobilier_periodes_desactivation (
    proprietaire_id, logement_id, desactive_le, desactive_par, motif
  )
  select l.proprietaire_id, l.id, now(), v_employee, 'SUPPRESSION_IMMEUBLE'
  from public.immobilier_logements l
  where l.immeuble_id = p_immeuble_id and l.archive is false
    and not exists (select 1 from public.immobilier_periodes_desactivation d
      where d.logement_id = l.id and d.reactive_le is null);
  update public.immobilier_logements set
    archive = true, desactive_le = now(), desactive_par = v_employee,
    motif_desactivation = 'SUPPRESSION_IMMEUBLE',
    supprime_le = now(), supprime_par = v_employee, updated_at = now()
  where immeuble_id = p_immeuble_id and proprietaire_id = v_owner
    and archive is false;
  update public.immobilier_immeubles set
    archive = true, supprime_le = now(), supprime_par = v_employee,
    updated_at = now()
  where id = p_immeuble_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_immeuble_immobilier_admin(uuid)
  from public, anon;
grant execute on function public.supprimer_immeuble_immobilier_admin(uuid)
  to authenticated;

create or replace function public.modifier_logement_immobilier_admin(
  p_logement_id uuid, p_nom text, p_reference text
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare v_owner uuid;
begin
  if auth.uid() is null or public.current_employe_role() <> 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'La modification d’un logement est réservée à l’administrateur.';
  end if;
  select l.proprietaire_id into v_owner from public.immobilier_logements l
  where l.id = p_logement_id and l.supprime_le is null for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Logement inaccessible.';
  end if;
  if nullif(btrim(p_reference), '') is null then
    raise exception using errcode = '22023', message = 'La référence du logement est obligatoire.';
  end if;
  update public.immobilier_logements set
    nom = coalesce(btrim(p_nom), ''), reference = btrim(p_reference),
    updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.modifier_logement_immobilier_admin(
  uuid, text, text
) from public, anon;
grant execute on function public.modifier_logement_immobilier_admin(
  uuid, text, text
) to authenticated;

create or replace function public.supprimer_logement_immobilier_admin(p_logement_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or public.current_employe_role() <> 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'La suppression d’un logement est réservée à l’administrateur.';
  end if;
  select l.proprietaire_id into v_owner from public.immobilier_logements l
  where l.id = p_logement_id and l.supprime_le is null for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Logement inaccessible.';
  end if;
  if not exists (select 1 from public.immobilier_periodes_desactivation d
      where d.logement_id = p_logement_id and d.reactive_le is null) then
    insert into public.immobilier_periodes_desactivation (
      proprietaire_id, logement_id, desactive_le, desactive_par, motif
    ) values (v_owner, p_logement_id, now(), v_employee, 'SUPPRESSION_ADMIN');
  end if;
  update public.immobilier_logements set
    archive = true, desactive_le = coalesce(desactive_le, now()),
    desactive_par = v_employee, motif_desactivation = 'SUPPRESSION_ADMIN',
    supprime_le = now(), supprime_par = v_employee, updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  update public.immobilier_notifications n set suspendue = true
  where n.proprietaire_id = v_owner and (
    (n.type_cible = 'ECHEANCE' and exists (select 1
      from public.immobilier_echeances e
      where e.id = n.cible_id and e.logement_id = p_logement_id))
    or (n.type_cible = 'FACTURE' and exists (select 1
      from public.immobilier_factures f
      where f.id = n.cible_id and f.logement_id = p_logement_id))
    or (n.type_cible = 'CONTRAT' and exists (select 1
      from public.immobilier_contrats c
      where c.id = n.cible_id and c.logement_id = p_logement_id))
  );
end
$function$;
revoke all on function public.supprimer_logement_immobilier_admin(uuid)
  from public, anon;
grant execute on function public.supprimer_logement_immobilier_admin(uuid)
  to authenticated;


-- Group-shared owners record the payment under the property's group.
create or replace function public.enregistrer_paiement_immobilier(
  p_cle_operation uuid,
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_logement_id uuid,
  p_echeance_id uuid,
  p_facture_id uuid,
  p_nature text,
  p_sens text,
  p_montant bigint,
  p_date_paiement date,
  p_periode_debut date,
  p_periode_fin date,
  p_mode_paiement text,
  p_reference_transaction text,
  p_justificatif_path text,
  p_observations text,
  p_remboursement_de uuid
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_owner uuid := p_proprietaire_id;
  v_groupe uuid;
  v_compte text;
  v_paiement uuid;
  v_logement uuid;
  v_reference_logement text;
  v_reference_paiement text;
  v_montant_attendu bigint;
  v_montant_net bigint;
  v_nature_facture text;
  v_original public.immobilier_paiements%rowtype;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès financier immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then
    v_owner := v_employe;
  end if;
  if v_owner is null or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501', message = 'Module immobilier désactivé.';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_paiement is null then
    raise exception using errcode = '22023', message = 'Paiement invalide.';
  end if;
  if p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023', message = 'Choisissez Espèces ou Mobile Money.';
  end if;
  if p_sens = 'SORTIE' then
    if p_nature <> 'REMBOURSEMENT' or p_remboursement_de is null then
      raise exception using errcode = '22023', message = 'Remboursement invalide.';
    end if;
    select p.* into v_original from public.immobilier_paiements p
    where p.id = p_remboursement_de and p.proprietaire_id = v_owner
      and p.sens = 'ENTREE' for update;
    if not found then
      raise exception using errcode = '23503', message = 'Paiement d’origine introuvable.';
    end if;
    if p_locataire_id is distinct from v_original.locataire_id
      or p_logement_id is distinct from v_original.logement_id then
      raise exception using errcode = '22023', message = 'Le remboursement doit concerner le même locataire et logement.';
    end if;
    p_echeance_id := v_original.echeance_id;
    p_facture_id := v_original.facture_id;
    select coalesce(sum(p.montant), 0)::bigint into v_montant_net
    from public.immobilier_paiements p
    where (p.id = p_remboursement_de or p.remboursement_de = p_remboursement_de)
      and p.proprietaire_id = v_owner;
    if p_montant > v_original.montant - (v_montant_net - v_original.montant) then
      raise exception using errcode = '22023', message = 'Le remboursement dépasse le montant encaissé.';
    end if;
  elsif p_sens <> 'ENTREE' or p_nature not in
    ('LOYER','CAUTION','EAU','ELECTRICITE','AUTRE_CHARGE')
    or p_remboursement_de is not null then
    raise exception using errcode = '22023', message = 'Nature ou sens de paiement invalide.';
  end if;
  if p_echeance_id is not null and p_facture_id is not null then
    raise exception using errcode = '22023', message = 'Une échéance ou une facture est requise, pas les deux.';
  end if;
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Justificatif immobilier invalide.';
  end if;
  select p.id into v_paiement from public.immobilier_paiements p
  where p.cle_operation = p_cle_operation and p.proprietaire_id = v_owner;
  if v_paiement is not null then return v_paiement; end if;
  select l.logement_id into v_logement
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = v_owner and not l.archive;
  if not found or v_logement <> p_logement_id then
    raise exception using errcode = '23503', message = 'Locataire ou logement introuvable.';
  end if;
  if p_sens = 'ENTREE' and p_echeance_id is not null then
    if p_nature <> 'LOYER' then
      raise exception using errcode = '22023', message = 'Nature de paiement incompatible avec le loyer.';
    end if;
    select e.montant_attendu, e.logement_id into v_montant_attendu, v_logement
    from public.immobilier_echeances e where e.id = p_echeance_id
      and e.proprietaire_id = v_owner and e.locataire_id = p_locataire_id
    for update;
    if not found or v_logement <> p_logement_id then
      raise exception using errcode = '23503', message = 'Échéance introuvable.';
    end if;
    select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)
      into v_montant_net from public.immobilier_paiements p
      where p.echeance_id = p_echeance_id and p.proprietaire_id = v_owner;
    if p_montant > greatest(v_montant_attendu - v_montant_net, 0) then
      raise exception using errcode = '22023', message = 'Le paiement dépasse le montant restant.';
    end if;
  end if;
  if p_sens = 'ENTREE' and p_facture_id is not null then
    select f.nature, f.montant, f.logement_id into v_nature_facture,
      v_montant_attendu, v_logement from public.immobilier_factures f
    where f.id = p_facture_id and f.proprietaire_id = v_owner
      and f.locataire_id = p_locataire_id and not f.archive for update;
    if not found or v_logement <> p_logement_id or p_nature <> v_nature_facture then
      raise exception using errcode = '23503', message = 'Facture introuvable ou incompatible.';
    end if;
    select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)
      into v_montant_net from public.immobilier_paiements p
      where p.facture_id = p_facture_id and p.proprietaire_id = v_owner;
    if p_montant > greatest(v_montant_attendu - v_montant_net, 0) then
      raise exception using errcode = '22023', message = 'Le paiement dépasse le montant restant.';
    end if;
  end if;
  select l.groupe_id, l.reference into v_groupe, v_reference_logement
  from public.immobilier_logements l
  where l.id = p_logement_id and l.proprietaire_id = v_owner;
  if v_groupe is null then
    raise exception using errcode = '42501', message = 'Le propriétaire doit être actif et rattaché à un groupe.';
  end if;
  if nullif(btrim(v_reference_logement), '') is null then
    raise exception using errcode = '22023', message = 'Le logement doit avoir une référence pour enregistrer un paiement.';
  end if;
  v_reference_paiement := format('%s-%s', btrim(v_reference_logement), to_char(p_date_paiement, 'DDMMYYYY'));
  v_compte := case p_mode_paiement when 'ESPECE' then 'ESPECE'
    when 'VIREMENT' then 'BANQUE' when 'AUTRE' then 'AUTRE' else 'MOMO' end;
  insert into public.immobilier_paiements (
    cle_operation, proprietaire_id, locataire_id, logement_id,
    echeance_id, facture_id, remboursement_de, nature, sens, montant,
    date_paiement, periode_debut, periode_fin, mode_paiement,
    reference_transaction, justificatif_path, observations, cree_par
  ) values (
    p_cle_operation, v_owner, p_locataire_id, p_logement_id,
    p_echeance_id, p_facture_id, p_remboursement_de, p_nature, p_sens, p_montant,
    p_date_paiement, p_periode_debut, p_periode_fin, p_mode_paiement,
    v_reference_paiement, p_justificatif_path,
    nullif(btrim(p_observations), ''), v_employe
  ) returning id into v_paiement;
  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description,
    cree_par, cle_operation, groupe_id, reference_transaction,
    source_transaction, immobilier_proprietaire_id, immobilier_paiement_id
  ) values (
    case p_sens when 'ENTREE' then 'VERSEMENT' else 'RETRAIT' end,
    p_montant,
    case p_sens when 'SORTIE' then v_compte else null end,
    case p_sens when 'ENTREE' then v_compte else null end,
    format('Immobilier · %s · %s', p_nature, v_paiement::text),
    auth.uid(), p_cle_operation, v_groupe,
    v_reference_paiement, 'IMMOBILIER', v_owner, v_paiement
  );
  return v_paiement;
end
$function$;


-- Shared owners attribute expenses to the property group.
create or replace function public.enregistrer_depense_immobiliere(
  p_cle_operation uuid,
  p_proprietaire_id uuid,
  p_immeuble_id uuid,
  p_logement_id uuid,
  p_categorie text,
  p_description text,
  p_montant bigint,
  p_date_depense date,
  p_mode_paiement text,
  p_reference_transaction text,
  p_justificatif_path text,
  p_observations text
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_group uuid;
  v_account text;
  v_expense uuid;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès financier immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then v_owner := v_employee; end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner)
    or p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_depense is null or nullif(btrim(p_description), '') is null then
    raise exception using errcode = '22023', message = 'Dépense immobilière invalide.';
  end if;
  if p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023', message = 'Choisissez Espèces ou Mobile Money.';
  end if;
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Justificatif immobilier invalide.';
  end if;
  if p_immeuble_id is not null and not exists (
    select 1 from public.immobilier_immeubles i
    where i.id = p_immeuble_id and i.proprietaire_id = v_owner
  ) then raise exception using errcode = '23503', message = 'Immeuble introuvable.'; end if;
  if p_logement_id is not null and not exists (
    select 1 from public.immobilier_logements l
    where l.id = p_logement_id and l.proprietaire_id = v_owner
      and (p_immeuble_id is null or l.immeuble_id = p_immeuble_id)
  ) then raise exception using errcode = '23503', message = 'Logement introuvable.'; end if;
  select d.id into v_expense from public.immobilier_depenses d
  where d.cle_operation = p_cle_operation and d.proprietaire_id = v_owner;
  if v_expense is not null then return v_expense; end if;
  select coalesce(
    (select l.groupe_id from public.immobilier_logements l
      where l.id = p_logement_id and l.proprietaire_id = v_owner),
    (select i.groupe_id from public.immobilier_immeubles i
      where i.id = p_immeuble_id and i.proprietaire_id = v_owner),
    (select e.groupe_id from public.employes e where e.id = v_owner)
  ) into v_group;
  if v_group is null then
    raise exception using errcode = '42501', message = 'Groupe propriétaire invalide.';
  end if;
  v_account := case p_mode_paiement when 'ESPECE' then 'ESPECE'
    when 'VIREMENT' then 'BANQUE' when 'AUTRE' then 'AUTRE' else 'MOMO' end;
  insert into public.immobilier_depenses (
    cle_operation, proprietaire_id, immeuble_id, logement_id, categorie,
    description, montant, date_depense, mode_paiement,
    reference_transaction, justificatif_path, observations, cree_par
  ) values (
    p_cle_operation, v_owner, p_immeuble_id, p_logement_id,
    coalesce(nullif(btrim(p_categorie), ''), 'AUTRE'), btrim(p_description),
    p_montant, p_date_depense, p_mode_paiement,
    nullif(btrim(p_reference_transaction), ''), p_justificatif_path,
    nullif(btrim(p_observations), ''), v_employee
  ) returning id into v_expense;
  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, description, cree_par, cle_operation,
    groupe_id, reference_transaction, source_transaction,
    immobilier_proprietaire_id, immobilier_depense_id
  ) values (
    'RETRAIT', p_montant, v_account,
    format('Immobilier · dépense · %s', btrim(p_description)), auth.uid(),
    p_cle_operation, v_group, nullif(btrim(p_reference_transaction), ''),
    'IMMOBILIER', v_owner, v_expense
  );
  return v_expense;
end
$function$;


-- Filter and show treasury transactions by their accounting date.
create or replace function public.obtenir_historique_tresorerie(
  p_limite integer default 5000,
  p_source text default 'TOUTES',
  p_debut date default null,
  p_fin date default null,
  p_compte text default null,
  p_type text default null,
  p_mode_paiement text default null,
  p_immeuble_id uuid default null,
  p_logement_id uuid default null,
  p_locataire_id uuid default null,
  p_nature text default null
)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text,
  created_at timestamp without time zone, numero_commande text,
  numero_depense text, date_comptable timestamptz, source_transaction text,
  reference_transaction text, immobilier_proprietaire_id uuid,
  immobilier_paiement_id uuid, immobilier_depense_id uuid,
  locataire_id uuid, locataire text, immeuble_id uuid, immeuble text,
  logement_id uuid, logement text, nature_versement text, mode_paiement text,
  groupe_id uuid
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '') not in
    ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès trésorerie requis.';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 10000
    or p_source not in ('TOUTES','COMMERCE','IMMOBILIER') then
    raise exception using errcode = '22023', message = 'Filtres de trésorerie invalides.';
  end if;
  return query
  select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
    m.description, m.created_at, m.numero_commande,
    coalesce(d.numero_depense, m.reference_transaction),
    coalesce(m.date_comptable, c.cree_le, ip.date_paiement::timestamp at time zone 'Africa/Douala', idp.date_depense::timestamp at time zone 'Africa/Douala', m.created_at at time zone 'UTC'),
    m.source_transaction, m.reference_transaction,
    m.immobilier_proprietaire_id, m.immobilier_paiement_id,
    m.immobilier_depense_id, l.id, concat_ws(' ', l.prenom, l.nom),
    i.id, i.nom, u.id, u.reference, ip.nature, ip.mode_paiement, m.groupe_id
  from public.tresorerie_mouvements m
  left join public.commandes_vente c on c.id = m.commande_id
  left join public.depenses d on d.id = m.depense_id
  left join public.immobilier_paiements ip on ip.id = m.immobilier_paiement_id
    and ip.proprietaire_id = m.immobilier_proprietaire_id
  left join public.immobilier_depenses idp on idp.id = m.immobilier_depense_id
    and idp.proprietaire_id = m.immobilier_proprietaire_id
  left join public.immobilier_locataires l on l.id = ip.locataire_id
    and l.proprietaire_id = ip.proprietaire_id
  left join public.immobilier_logements u
    on u.id = coalesce(ip.logement_id, idp.logement_id)
    and u.proprietaire_id = m.immobilier_proprietaire_id
  left join public.immobilier_immeubles i
    on i.id = coalesce(u.immeuble_id, idp.immeuble_id)
    and i.proprietaire_id = m.immobilier_proprietaire_id
  where app_private.groupe_visible(m.groupe_id)
    and (p_source = 'TOUTES' or m.source_transaction = p_source)
    and (p_debut is null or (coalesce(m.date_comptable, c.cree_le, ip.date_paiement::timestamp at time zone 'Africa/Douala', idp.date_depense::timestamp at time zone 'Africa/Douala', m.created_at at time zone 'UTC')
      at time zone 'Africa/Douala')::date >= p_debut)
    and (p_fin is null or (coalesce(m.date_comptable, c.cree_le, ip.date_paiement::timestamp at time zone 'Africa/Douala', idp.date_depense::timestamp at time zone 'Africa/Douala', m.created_at at time zone 'UTC')
      at time zone 'Africa/Douala')::date <= p_fin)
    and (p_compte is null or p_compte in (m.compte_source_type, m.compte_dest_type))
    and (p_type is null or m.type = p_type)
    and (p_mode_paiement is null or ip.mode_paiement = p_mode_paiement)
    and (p_immeuble_id is null or i.id = p_immeuble_id)
    and (p_logement_id is null or u.id = p_logement_id)
    and (p_locataire_id is null or l.id = p_locataire_id)
    and (p_nature is null or ip.nature = p_nature)
  order by coalesce(m.date_comptable, c.cree_le, ip.date_paiement::timestamp at time zone 'Africa/Douala', idp.date_depense::timestamp at time zone 'Africa/Douala', m.created_at at time zone 'UTC') desc, m.id desc
  limit p_limite;
end
$function$;
revoke all on function public.obtenir_historique_tresorerie(
  integer, text, date, date, text, text, text, uuid, uuid, uuid, text
) from public, anon;
grant execute on function public.obtenir_historique_tresorerie(
  integer, text, date, date, text, text, text, uuid, uuid, uuid, text
) to authenticated;


-- Group statistics use the accounting date for historical property payments.
create or replace function public.dashboard_ca_administrateur_groupe(
  p_groupe_id uuid, p_mois date
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_semaine date := date_trunc('week', now() at time zone 'Africa/Douala')::date;
  v_mois_courant date := date_trunc('month', now() at time zone 'Africa/Douala')::date;
  v_annee date := date_trunc('year', now() at time zone 'Africa/Douala')::date;
  v_mois date;
  v_resultat jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.actif is true and e.role = 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id
  ) or p_mois is null then
    raise exception using errcode = '22023', message = 'Groupe ou mois invalide.';
  end if;
  v_mois := date_trunc('month', p_mois::timestamp)::date;

  with mouvements as (
    select coalesce(m.date_comptable, c.cree_le, m.created_at at time zone 'UTC') as date_comptable,
      case when m.montant < 0 then null
        when m.type = 'VERSEMENT' then m.montant else -m.montant end::bigint as total
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = m.commande_id
    where m.groupe_id = p_groupe_id and m.type in ('VERSEMENT', 'RETRAIT')
    union all
    select coalesce(c.cree_le, v.created_at),
      case when v.total < 0 then null else v.total::bigint end
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
      ))
  ), jours as (
    select (date_comptable at time zone 'Africa/Douala')::date as jour,
      sum(total)::bigint as total, bool_or(total is null) as invalide
    from mouvements
    where date_comptable >=
      (least(v_annee, v_semaine, v_mois)::timestamp at time zone 'Africa/Douala')
      and date_comptable <
      (greatest(v_annee + interval '1 year', v_semaine + interval '7 days',
        v_mois + interval '1 month') at time zone 'Africa/Douala')
    group by 1
  )
  select jsonb_build_object(
    'montant_invalide', coalesce(bool_or(invalide), false),
    'ca_semaine', coalesce(sum(total) filter (
      where jour >= v_semaine and jour < v_semaine + 7), 0),
    'ca_mois', coalesce(sum(total) filter (
      where jour >= v_mois_courant and jour < v_mois_courant + interval '1 month'), 0),
    'ca_annee', coalesce(sum(total) filter (
      where jour >= v_annee and jour < v_annee + interval '1 year'), 0),
    'jours', coalesce(jsonb_agg(jsonb_build_object('date', jour, 'total', total)
      order by jour) filter (
        where jour >= v_mois and jour < v_mois + interval '1 month'), '[]'::jsonb)
  ) into v_resultat from jours;
  if (v_resultat ->> 'montant_invalide')::boolean then
    raise exception using errcode = '22023', message = 'Montant de chiffre d’affaires invalide.';
  end if;
  return v_resultat - 'montant_invalide';
end
$function$;

revoke all on function public.dashboard_ca_administrateur_groupe(uuid, date)
  from public, anon, authenticated;
grant execute on function public.dashboard_ca_administrateur_groupe(uuid, date)
  to authenticated;

-- Les gestionnaires autorisés par le propriétaire peuvent créer des locataires,
-- consulter paiements/dépenses et déposer des dépenses pour décision.
drop policy if exists immobilier_locataires_insert on public.immobilier_locataires;
create policy immobilier_locataires_insert on public.immobilier_locataires
for insert to authenticated
with check (app_private.immobilier_autorise_proprietaire(proprietaire_id));

drop policy if exists immobilier_documents_locataires_select
  on public.immobilier_documents_locataires;
create policy immobilier_documents_locataires_select
  on public.immobilier_documents_locataires for select to authenticated
  using (app_private.immobilier_autorise_proprietaire(proprietaire_id));
drop policy if exists immobilier_documents_locataires_insert
  on public.immobilier_documents_locataires;
create policy immobilier_documents_locataires_insert
  on public.immobilier_documents_locataires for insert to authenticated
  with check (
    app_private.immobilier_autorise_proprietaire(proprietaire_id)
    and (cree_par is null or cree_par = public.current_employe_id())
    and split_part(document_path, '/', 1) = proprietaire_id::text
  );

drop policy if exists immobilier_paiements_select on public.immobilier_paiements;
create policy immobilier_paiements_select on public.immobilier_paiements
for select to authenticated
using (app_private.immobilier_autorise_proprietaire(proprietaire_id));
drop policy if exists immobilier_echeances_select on public.immobilier_echeances;
create policy immobilier_echeances_select on public.immobilier_echeances
for select to authenticated
using (app_private.immobilier_autorise_proprietaire(proprietaire_id));

alter table public.immobilier_depenses
  add column if not exists statut_validation text not null default 'VALIDEE',
  add column if not exists soumise_par uuid references public.employes(id),
  add column if not exists soumise_le timestamptz,
  add column if not exists validee_par uuid references public.employes(id),
  add column if not exists validee_le timestamptz,
  add column if not exists motif_refus text;
alter table public.immobilier_depenses
  drop constraint if exists immobilier_depenses_statut_validation_check;
alter table public.immobilier_depenses
  add constraint immobilier_depenses_statut_validation_check
  check (statut_validation in ('EN_ATTENTE_PROPRIETAIRE','VALIDEE','REFUSEE'));

drop policy if exists immobilier_depenses_select on public.immobilier_depenses;
create policy immobilier_depenses_select on public.immobilier_depenses
for select to authenticated
using (app_private.immobilier_autorise_proprietaire(proprietaire_id));

create or replace function public.invalider_confirmation_contrat_immobilier(
  p_contrat_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid;
begin
  if auth.uid() is null or public.current_employe_role() <> 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut invalider une confirmation.';
  end if;
  select c.proprietaire_id into v_owner
  from public.immobilier_contrats c
  where c.id = p_contrat_id and c.archive is false
    and c.confirme_par_proprietaire is true
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Contrat confirmé inaccessible.';
  end if;
  update public.immobilier_contrats set
    confirme_par_proprietaire = false,
    confirme_le = null,
    confirme_par = null,
    updated_at = now()
  where id = p_contrat_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.invalider_confirmation_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.invalider_confirmation_contrat_immobilier(uuid)
  to authenticated;

create or replace function public.soumettre_depense_immobiliere(
  p_cle_operation uuid,
  p_proprietaire_id uuid,
  p_immeuble_id uuid,
  p_logement_id uuid,
  p_categorie text,
  p_description text,
  p_montant bigint,
  p_date_depense date,
  p_mode_paiement text,
  p_reference_transaction text default null,
  p_justificatif_path text default null,
  p_observations text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_group uuid;
  v_expense uuid;
begin
  if auth.uid() is null
    or public.current_employe_role() <> 'GESTIONNAIRE'
    or v_owner is null
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Gestionnaire autorisé requis pour soumettre cette dépense.';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_depense is null or nullif(btrim(p_description), '') is null
    or p_categorie not in (
      'PLOMBERIE','ELECTRICITE','PEINTURE','CARRELAGE','ETANCHEITE','AUTRE'
    ) or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Catégorie, date, montant ou mode de paiement invalide.';
  end if;
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Justificatif immobilier invalide.';
  end if;
  if p_immeuble_id is not null and not exists (
    select 1 from public.immobilier_immeubles i
    where i.id = p_immeuble_id and i.proprietaire_id = v_owner and not i.archive
  ) then
    raise exception using errcode = '23503', message = 'Immeuble introuvable.';
  end if;
  if p_logement_id is not null and not exists (
    select 1 from public.immobilier_logements l
    where l.id = p_logement_id and l.proprietaire_id = v_owner
      and not l.archive
      and (p_immeuble_id is null or l.immeuble_id = p_immeuble_id)
  ) then
    raise exception using errcode = '23503', message = 'Logement introuvable.';
  end if;
  select d.id into v_expense from public.immobilier_depenses d
  where d.cle_operation = p_cle_operation and d.proprietaire_id = v_owner;
  if v_expense is not null then return v_expense; end if;
  select coalesce(
    (select l.groupe_id from public.immobilier_logements l
      where l.id = p_logement_id and l.proprietaire_id = v_owner),
    (select i.groupe_id from public.immobilier_immeubles i
      where i.id = p_immeuble_id and i.proprietaire_id = v_owner),
    (select e.groupe_id from public.employes e where e.id = v_owner)
  ) into v_group;
  if v_group is null then
    raise exception using errcode = '42501', message = 'Groupe propriétaire invalide.';
  end if;
  insert into public.immobilier_depenses (
    cle_operation, proprietaire_id, immeuble_id, logement_id, categorie,
    description, montant, date_depense, mode_paiement,
    reference_transaction, justificatif_path, observations, cree_par,
    statut_validation, soumise_par, soumise_le
  ) values (
    p_cle_operation, v_owner, p_immeuble_id, p_logement_id, p_categorie,
    btrim(p_description), p_montant, p_date_depense, p_mode_paiement,
    nullif(btrim(p_reference_transaction), ''), p_justificatif_path,
    nullif(btrim(p_observations), ''), v_employee,
    'EN_ATTENTE_PROPRIETAIRE', v_employee, now()
  ) returning id into v_expense;
  return v_expense;
end
$function$;
revoke all on function public.soumettre_depense_immobiliere(
  uuid, uuid, uuid, uuid, text, text, bigint, date, text, text, text, text
) from public, anon;
grant execute on function public.soumettre_depense_immobiliere(
  uuid, uuid, uuid, uuid, text, text, bigint, date, text, text, text, text
) to authenticated;

create or replace function public.decider_depense_immobiliere(
  p_depense_id uuid,
  p_accepter boolean,
  p_motif text default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_group uuid;
  v_expense public.immobilier_depenses%rowtype;
  v_account text;
begin
  if auth.uid() is null or v_role <> 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut valider ou refuser cette dépense.';
  end if;
  select d.* into v_expense from public.immobilier_depenses d
  where d.id = p_depense_id for update;
  if not found then
    raise exception using errcode = '23503', message = 'Dépense introuvable.';
  end if;
  v_owner := v_expense.proprietaire_id;
  if not app_private.immobilier_peut_gerer(v_owner)
    or v_expense.statut_validation <> 'EN_ATTENTE_PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Cette dépense n’attend pas une décision de votre profil.';
  end if;
  if p_accepter is not true then
    update public.immobilier_depenses set
      statut_validation = 'REFUSEE', validee_par = v_employee,
      validee_le = now(), motif_refus = nullif(btrim(p_motif), '')
    where id = p_depense_id;
    return;
  end if;
  select coalesce(
    (select l.groupe_id from public.immobilier_logements l
      where l.id = v_expense.logement_id and l.proprietaire_id = v_owner),
    (select i.groupe_id from public.immobilier_immeubles i
      where i.id = v_expense.immeuble_id and i.proprietaire_id = v_owner),
    (select e.groupe_id from public.employes e where e.id = v_owner)
  ) into v_group;
  if v_group is null then
    raise exception using errcode = '42501', message = 'Groupe propriétaire invalide.';
  end if;
  v_account := case v_expense.mode_paiement
    when 'ESPECE' then 'ESPECE' else 'MOMO' end;
  update public.immobilier_depenses set
    statut_validation = 'VALIDEE', validee_par = v_employee,
    validee_le = now(), motif_refus = null
  where id = p_depense_id;
  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, description, cree_par, cle_operation,
    groupe_id, reference_transaction, source_transaction,
    immobilier_proprietaire_id, immobilier_depense_id
  ) values (
    'RETRAIT', v_expense.montant, v_account,
    format('Immobilier · dépense · %s', v_expense.description), auth.uid(),
    v_expense.cle_operation, v_group, v_expense.reference_transaction,
    'IMMOBILIER', v_owner, v_expense.id
  );
end
$function$;
revoke all on function public.decider_depense_immobiliere(uuid, boolean, text)
  from public, anon;
grant execute on function public.decider_depense_immobiliere(uuid, boolean, text)
  to authenticated;

-- Les factures récurrentes sont générées au jour de leur occurrence.
alter table public.immobilier_factures
  add column if not exists facture_recurrente_id uuid,
  add column if not exists date_occurrence date;

create table if not exists public.immobilier_factures_recurrentes (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  logement_id uuid not null,
  contrat_id uuid not null,
  nature text not null check (nature in ('EAU','ELECTRICITE','AUTRE_CHARGE')),
  libelle text not null check (length(btrim(libelle)) > 0),
  montant bigint not null check (montant > 0),
  frequence text not null check (
    frequence in ('MENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','CONTRAT')
  ),
  intervalle_mois integer not null check (intervalle_mois > 0),
  prochaine_occurrence date not null,
  date_fin date not null,
  document_path text,
  active boolean not null default true,
  cree_par uuid not null references public.employes(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict,
  foreign key (contrat_id, proprietaire_id)
    references public.immobilier_contrats(id, proprietaire_id) on delete restrict
);
alter table public.immobilier_factures
  drop constraint if exists immobilier_factures_recurrente_fkey;
alter table public.immobilier_factures
  add constraint immobilier_factures_recurrente_fkey
  foreign key (facture_recurrente_id, proprietaire_id)
  references public.immobilier_factures_recurrentes(id, proprietaire_id)
  on delete restrict;
create unique index if not exists immobilier_factures_recurrente_occurrence_uidx
  on public.immobilier_factures(facture_recurrente_id, date_occurrence)
  where facture_recurrente_id is not null;
create index if not exists immobilier_factures_recurrentes_a_generer_idx
  on public.immobilier_factures_recurrentes(proprietaire_id, prochaine_occurrence)
  where active;

alter table public.immobilier_factures_recurrentes enable row level security;
revoke all on public.immobilier_factures_recurrentes from public, anon, authenticated;
grant select on public.immobilier_factures_recurrentes to authenticated;
drop policy if exists immobilier_factures_recurrentes_select
  on public.immobilier_factures_recurrentes;
create policy immobilier_factures_recurrentes_select
  on public.immobilier_factures_recurrentes for select to authenticated
  using (app_private.immobilier_autorise_proprietaire(proprietaire_id));

create or replace function public.creer_facture_recurrente_immobiliere(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_logement_id uuid,
  p_contrat_id uuid,
  p_nature text,
  p_libelle text,
  p_premiere_occurrence date,
  p_montant bigint,
  p_frequence text,
  p_document_path text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_contract public.immobilier_contrats%rowtype;
  v_intervalle integer;
  v_schedule uuid;
begin
  if auth.uid() is null or v_owner is null
    or not app_private.immobilier_peut_facturer(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès à la facturation immobilière refusé.';
  end if;
  if v_role not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or p_nature not in ('EAU','ELECTRICITE','AUTRE_CHARGE')
    or nullif(btrim(p_libelle), '') is null or p_montant is null
    or p_montant <= 0 or p_premiere_occurrence is null
    or p_frequence not in ('MENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','CONTRAT') then
    raise exception using errcode = '22023', message = 'Informations de récurrence invalides.';
  end if;
  if p_document_path is not null
    and split_part(p_document_path, '/', 1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Document immobilier invalide.';
  end if;
  select c.* into v_contract
  from public.immobilier_contrats c
  join public.immobilier_locataires l on l.id = c.locataire_id
    and l.proprietaire_id = c.proprietaire_id
  join public.immobilier_logements g on g.id = c.logement_id
    and g.proprietaire_id = c.proprietaire_id
  where c.id = p_contrat_id and c.proprietaire_id = v_owner
    and c.locataire_id = p_locataire_id and c.logement_id = p_logement_id
    and c.archive is false and l.archive is false and l.date_sortie is null
    and g.archive is false
  for update of c;
  if not found then
    raise exception using errcode = '23503', message = 'Contrat actif du locataire introuvable.';
  end if;
  if p_premiere_occurrence < v_contract.date_debut
    or p_premiere_occurrence > v_contract.date_fin then
    raise exception using errcode = '22023',
      message = 'La première occurrence doit se trouver dans la période du contrat.';
  end if;
  v_intervalle := case p_frequence
    when 'MENSUELLE' then 1
    when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6
    when 'CONTRAT' then case v_contract.frequence
      when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
      when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
      when 'TOTALITE' then greatest(
        extract(year from age(v_contract.date_fin + 1, v_contract.date_debut))::integer * 12
        + extract(month from age(v_contract.date_fin + 1, v_contract.date_debut))::integer
        + case when extract(day from age(v_contract.date_fin + 1, v_contract.date_debut)) > 0
          then 1 else 0 end, 1)
      else 1 end
  end;
  if p_frequence = 'CONTRAT' and v_contract.frequence = 'TOTALITE'
    and p_premiere_occurrence <> v_contract.date_fin then
    raise exception using errcode = '22023',
      message = 'Pour une séquence Totalité, la première facture doit être datée de la fin du contrat.';
  end if;
  insert into public.immobilier_factures_recurrentes (
    proprietaire_id, locataire_id, logement_id, contrat_id, nature, libelle,
    montant, frequence, intervalle_mois, prochaine_occurrence, date_fin,
    document_path, cree_par
  ) values (
    v_owner, p_locataire_id, p_logement_id, p_contrat_id, p_nature,
    btrim(p_libelle), p_montant, p_frequence, v_intervalle,
    p_premiere_occurrence, v_contract.date_fin, p_document_path, v_employee
  ) returning id into v_schedule;
  return v_schedule;
end
$function$;
revoke all on function public.creer_facture_recurrente_immobiliere(
  uuid, uuid, uuid, uuid, text, text, date, bigint, text, text
) from public, anon;
grant execute on function public.creer_facture_recurrente_immobiliere(
  uuid, uuid, uuid, uuid, text, text, date, bigint, text, text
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

create or replace function public.generer_factures_recurrentes_immobilier(
  p_proprietaire_id uuid
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or p_proprietaire_id is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Accès au module immobilier refusé.';
  end if;
  return app_private.generer_factures_recurrentes_immobilier(
    p_proprietaire_id, (now() at time zone 'Africa/Douala')::date
  );
end
$function$;
revoke all on function public.generer_factures_recurrentes_immobilier(uuid)
  from public, anon;
grant execute on function public.generer_factures_recurrentes_immobilier(uuid)
  to authenticated;

do $cron$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job
    where jobname = 'immobilier-factures-recurrentes';
    perform cron.schedule(
      'immobilier-factures-recurrentes', '0 23 * * *',
      'select app_private.generer_factures_recurrentes_immobilier(e.id) from public.employes e join public.immobilier_acces_proprietaires a on a.proprietaire_id = e.id and a.actif where e.role = ''PROPRIETAIRE'' and e.actif'
    );
  end if;
end
$cron$;

-- La caution déjà encaissée peut solder des factures sans nouvel encaissement.
create table if not exists public.immobilier_imputations_caution (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  facture_id uuid not null,
  caution_paiement_id uuid not null,
  montant bigint not null check (montant > 0),
  cree_par uuid not null references public.employes(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (caution_paiement_id, facture_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (facture_id, proprietaire_id)
    references public.immobilier_factures(id, proprietaire_id) on delete restrict,
  foreign key (caution_paiement_id, proprietaire_id)
    references public.immobilier_paiements(id, proprietaire_id) on delete restrict
);
alter table public.immobilier_imputations_caution enable row level security;
revoke all on public.immobilier_imputations_caution from public, anon, authenticated;
grant select on public.immobilier_imputations_caution to authenticated;
drop policy if exists immobilier_imputations_caution_select
  on public.immobilier_imputations_caution;
create policy immobilier_imputations_caution_select
  on public.immobilier_imputations_caution for select to authenticated
  using (app_private.immobilier_autorise_proprietaire(proprietaire_id));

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
    when f.date_limite < (now() at time zone 'Africa/Douala')::date then 'RETARD'
    when f.date_limite <= (now() at time zone 'Africa/Douala')::date then 'EN_ATTENTE'
    when coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0) > 0
      then 'PARTIELLE'
    else 'A_VENIR'
  end as statut,
  f.archive, f.created_at, f.updated_at,
  f.facture_recurrente_id, f.date_occurrence,
  coalesce(c.montant_impute, 0)::bigint as montant_caution_impute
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

create or replace function public.imputer_caution_sur_factures_immobilier(
  p_locataire_id uuid,
  p_facture_ids uuid[]
)
returns bigint
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_date_sortie date;
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_count integer;
  v_required bigint := 0;
  v_available bigint := 0;
  v_bill record;
  v_caution record;
  v_remaining bigint;
  v_caution_remaining bigint;
  v_part bigint;
begin
  if auth.uid() is null or v_role <> 'PROPRIETAIRE'
    or p_locataire_id is null or coalesce(cardinality(p_facture_ids), 0) = 0 then
    raise exception using errcode = '42501',
      message = 'Le propriétaire doit sélectionner les factures après inspection.';
  end if;
  select l.proprietaire_id, l.date_sortie into v_owner, v_date_sortie
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found then
    select l.proprietaire_id, l.date_sortie into v_owner, v_date_sortie
    from public.immobilier_locataires l where l.id = p_locataire_id for update;
  end if;
  if v_owner is null or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501', message = 'Locataire inaccessible.';
  end if;
  if v_date_sortie is null and exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id and c.proprietaire_id = v_owner
      and c.archive is false and c.date_fin >= v_today
  ) then
    raise exception using errcode = '22023',
      message = 'Enregistrez d’abord la sortie du locataire ou la fin du contrat.';
  end if;
  select count(distinct f.id) into v_count
  from unnest(p_facture_ids) selected(id)
  join public.immobilier_factures f on f.id = selected.id
    and f.proprietaire_id = v_owner and f.locataire_id = p_locataire_id
    and f.archive is false;
  if v_count <> cardinality(p_facture_ids) then
    raise exception using errcode = '22023',
      message = 'Une facture sélectionnée est inaccessible ou répétée.';
  end if;
  select coalesce(sum(v.montant_restant), 0)::bigint into v_required
  from public.immobilier_v_factures v
  where v.id = any(p_facture_ids) and v.proprietaire_id = v_owner
    and v.locataire_id = p_locataire_id and v.archive is false;
  select coalesce(sum(greatest(cp.montant
    - coalesce(remboursements.montant, 0)
    - coalesce(imputations.montant, 0), 0)), 0)::bigint into v_available
  from public.immobilier_paiements cp
  left join lateral (
    select coalesce(sum(r.montant), 0)::bigint as montant
    from public.immobilier_paiements r
    where r.remboursement_de = cp.id and r.sens = 'SORTIE'
      and r.proprietaire_id = cp.proprietaire_id
  ) remboursements on true
  left join lateral (
    select coalesce(sum(i.montant), 0)::bigint as montant
    from public.immobilier_imputations_caution i
    where i.caution_paiement_id = cp.id
      and i.proprietaire_id = cp.proprietaire_id
  ) imputations on true
  where cp.proprietaire_id = v_owner and cp.locataire_id = p_locataire_id
    and cp.nature = 'CAUTION' and cp.sens = 'ENTREE';
  if v_available < v_required then
    raise exception using errcode = '22023',
      message = format('Caution insuffisante : %s FCFA disponibles pour %s FCFA de factures.',
        v_available, v_required);
  end if;

  for v_bill in
    select f.id, greatest(f.montant - coalesce(p.montant, 0)
      - coalesce(i.montant, 0), 0)::bigint as restant
    from public.immobilier_factures f
    left join lateral (
      select coalesce(sum(case pay.sens when 'ENTREE' then pay.montant
        else -pay.montant end), 0)::bigint as montant
      from public.immobilier_paiements pay
      where pay.facture_id = f.id and pay.proprietaire_id = f.proprietaire_id
    ) p on true
    left join lateral (
      select coalesce(sum(a.montant), 0)::bigint as montant
      from public.immobilier_imputations_caution a
      where a.facture_id = f.id and a.proprietaire_id = f.proprietaire_id
    ) i on true
    where f.id = any(p_facture_ids) and f.proprietaire_id = v_owner
      and f.locataire_id = p_locataire_id and f.archive is false
    order by f.date_limite, f.id
    for update of f
  loop
    v_remaining := v_bill.restant;
    for v_caution in
      select cp.id, cp.montant,
        coalesce(r.montant, 0)::bigint as rembourse,
        coalesce(i.montant, 0)::bigint as impute
      from public.immobilier_paiements cp
      left join lateral (
        select sum(p.montant)::bigint as montant
        from public.immobilier_paiements p
        where p.remboursement_de = cp.id and p.sens = 'SORTIE'
          and p.proprietaire_id = cp.proprietaire_id
      ) r on true
      left join lateral (
        select sum(a.montant)::bigint as montant
        from public.immobilier_imputations_caution a
        where a.caution_paiement_id = cp.id
          and a.proprietaire_id = cp.proprietaire_id
      ) i on true
      where cp.proprietaire_id = v_owner and cp.locataire_id = p_locataire_id
        and cp.nature = 'CAUTION' and cp.sens = 'ENTREE'
      order by cp.date_paiement, cp.id
      for update of cp
    loop
      exit when v_remaining <= 0;
      v_caution_remaining := greatest(
        v_caution.montant - v_caution.rembourse - v_caution.impute, 0
      );
      if v_caution_remaining <= 0 then continue; end if;
      v_part := least(v_remaining, v_caution_remaining);
      insert into public.immobilier_imputations_caution (
        proprietaire_id, locataire_id, facture_id, caution_paiement_id,
        montant, cree_par
      ) values (
        v_owner, p_locataire_id, v_bill.id, v_caution.id, v_part, v_employee
      ) on conflict (caution_paiement_id, facture_id) do update
        set montant = public.immobilier_imputations_caution.montant + excluded.montant;
      v_remaining := v_remaining - v_part;
    end loop;
    if v_remaining > 0 then
      raise exception using errcode = '40001',
        message = 'La caution disponible a changé; relancez le règlement.';
    end if;
  end loop;
  return v_required;
end
$function$;
revoke all on function public.imputer_caution_sur_factures_immobilier(uuid, uuid[])
  from public, anon;
grant execute on function public.imputer_caution_sur_factures_immobilier(uuid, uuid[])
  to authenticated;
