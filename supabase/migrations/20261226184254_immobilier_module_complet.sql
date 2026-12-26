-- Module Immobilier, accès propriétaires, échéances et source de trésorerie.

alter table public.tresorerie_comptes
  drop constraint if exists tresorerie_comptes_type_check;
alter table public.tresorerie_comptes
  add constraint tresorerie_comptes_type_check
  check (type in ('ESPECE', 'MOMO', 'BANQUE', 'AUTRE'));
insert into public.tresorerie_comptes (type, solde)
values ('BANQUE', 0), ('AUTRE', 0)
on conflict (type) do nothing;

alter table public.tresorerie_mouvements
  add column if not exists source_transaction text not null default 'COMMERCE',
  add column if not exists immobilier_proprietaire_id uuid
    references public.employes(id) on delete restrict,
  add column if not exists immobilier_paiement_id uuid,
  add column if not exists immobilier_depense_id uuid;
alter table public.tresorerie_mouvements
  add constraint tresorerie_mouvements_source_transaction_check
  check (source_transaction in ('COMMERCE', 'IMMOBILIER'));

create table public.immobilier_acces_proprietaires (
  proprietaire_id uuid primary key references public.employes(id) on delete cascade,
  actif boolean not null default false,
  modifie_par uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table public.immobilier_immeubles (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  nom text not null check (length(btrim(nom)) > 0),
  adresse text not null default '',
  localisation text not null default '',
  photo_path text,
  observations text,
  archive boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, proprietaire_id)
);

create table public.immobilier_logements (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  immeuble_id uuid not null,
  reference text not null check (length(btrim(reference)) > 0),
  etage text not null default '',
  type_logement text not null default 'AUTRE'
    check (type_logement in ('APPARTEMENT','STUDIO','MAISON','LOCAL_COMMERCIAL','AUTRE')),
  loyer_mensuel bigint not null default 0 check (loyer_mensuel >= 0),
  statut text not null default 'DISPONIBLE'
    check (statut in ('OCCUPE','DISPONIBLE','MAINTENANCE')),
  archive boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  unique (immeuble_id, reference),
  foreign key (immeuble_id, proprietaire_id)
    references public.immobilier_immeubles(id, proprietaire_id) on delete restrict
);

create table public.immobilier_locataires (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  logement_id uuid not null,
  prenom text not null check (length(btrim(prenom)) > 0),
  nom text not null check (length(btrim(nom)) > 0),
  telephone text not null default '',
  whatsapp text not null default '',
  email text not null default '',
  photo_path text,
  montant_caution bigint not null default 0 check (montant_caution >= 0),
  date_entree date not null,
  observations text,
  archive boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict
);

create table public.immobilier_contrats (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  logement_id uuid not null,
  contrat_precedent_id uuid,
  date_debut date not null,
  date_fin date not null,
  premiere_echeance date not null,
  loyer_mensuel bigint not null check (loyer_mensuel > 0),
  montant_caution bigint not null default 0 check (montant_caution >= 0),
  frequence text not null default 'MENSUELLE'
    check (frequence in ('MENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','PERSONNALISEE')),
  intervalle_mois integer not null default 1 check (intervalle_mois between 1 and 12),
  document_path text,
  statut text not null default 'ACTIF'
    check (statut in ('ACTIF','RENOUVELE','TERMINE')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict,
  foreign key (contrat_precedent_id, proprietaire_id)
    references public.immobilier_contrats(id, proprietaire_id) on delete restrict,
  check (date_fin >= date_debut),
  check (premiere_echeance >= date_debut)
);

create table public.immobilier_echeances (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  contrat_id uuid not null,
  locataire_id uuid not null,
  logement_id uuid not null,
  periode_debut date not null,
  periode_fin date not null,
  date_limite date not null,
  montant_attendu bigint not null check (montant_attendu > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (contrat_id, periode_debut),
  unique (id, proprietaire_id),
  foreign key (contrat_id, proprietaire_id)
    references public.immobilier_contrats(id, proprietaire_id) on delete restrict,
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict,
  check (periode_fin >= periode_debut)
);

create table public.immobilier_factures (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  logement_id uuid not null,
  nature text not null default 'AUTRE_CHARGE'
    check (nature in ('EAU','ELECTRICITE','AUTRE_CHARGE')),
  libelle text not null check (length(btrim(libelle)) > 0),
  periode_debut date,
  periode_fin date,
  date_limite date not null,
  montant bigint not null check (montant > 0),
  document_path text,
  archive boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict,
  check (periode_fin is null or periode_debut is null or periode_fin >= periode_debut)
);

create table public.immobilier_paiements (
  id uuid primary key default gen_random_uuid(),
  cle_operation uuid not null unique,
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  logement_id uuid not null,
  echeance_id uuid,
  facture_id uuid,
  remboursement_de uuid references public.immobilier_paiements(id) on delete restrict,
  nature text not null
    check (nature in ('LOYER','CAUTION','EAU','ELECTRICITE','AUTRE_CHARGE','REMBOURSEMENT')),
  sens text not null check (sens in ('ENTREE','SORTIE')),
  montant bigint not null check (montant > 0),
  date_paiement date not null,
  periode_debut date,
  periode_fin date,
  mode_paiement text not null
    check (mode_paiement in ('ESPECE','MOMO','ORANGE_MONEY','VIREMENT','AUTRE')),
  reference_transaction text,
  justificatif_path text,
  observations text,
  cree_par uuid not null references public.employes(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict,
  foreign key (echeance_id, proprietaire_id)
    references public.immobilier_echeances(id, proprietaire_id) on delete restrict,
  foreign key (facture_id, proprietaire_id)
    references public.immobilier_factures(id, proprietaire_id) on delete restrict,
  check (echeance_id is null or facture_id is null),
  check ((nature = 'REMBOURSEMENT') = (sens = 'SORTIE'))
);

create table public.immobilier_depenses (
  id uuid primary key default gen_random_uuid(),
  cle_operation uuid not null unique,
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  immeuble_id uuid,
  logement_id uuid,
  categorie text not null default 'ENTRETIEN',
  description text not null check (length(btrim(description)) > 0),
  montant bigint not null check (montant > 0),
  date_depense date not null,
  mode_paiement text not null
    check (mode_paiement in ('ESPECE','MOMO','ORANGE_MONEY','VIREMENT','AUTRE')),
  reference_transaction text,
  justificatif_path text,
  observations text,
  cree_par uuid not null references public.employes(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (id, proprietaire_id),
  foreign key (immeuble_id, proprietaire_id)
    references public.immobilier_immeubles(id, proprietaire_id) on delete restrict,
  foreign key (logement_id, proprietaire_id)
    references public.immobilier_logements(id, proprietaire_id) on delete restrict
);

create table public.immobilier_notifications (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  evenement text not null,
  type_cible text not null check (type_cible in ('ECHEANCE','FACTURE','CONTRAT')),
  cible_id uuid not null,
  date_cible date not null,
  titre text not null,
  message text not null,
  lue_le timestamptz,
  created_at timestamptz not null default now(),
  unique (proprietaire_id, evenement, type_cible, cible_id, date_cible)
);

alter table public.tresorerie_mouvements
  add constraint tresorerie_mouvements_immobilier_paiement_fkey
    foreign key (immobilier_paiement_id)
    references public.immobilier_paiements(id) on delete restrict,
  add constraint tresorerie_mouvements_immobilier_depense_fkey
    foreign key (immobilier_depense_id)
    references public.immobilier_depenses(id) on delete restrict;

create index immobilier_logements_proprietaire_idx
  on public.immobilier_logements(proprietaire_id, immeuble_id, statut);
create index immobilier_locataires_proprietaire_idx
  on public.immobilier_locataires(proprietaire_id, archive, nom, prenom);
create index immobilier_contrats_proprietaire_fin_idx
  on public.immobilier_contrats(proprietaire_id, date_fin, statut);
create index immobilier_echeances_proprietaire_date_idx
  on public.immobilier_echeances(proprietaire_id, date_limite);
create index immobilier_factures_proprietaire_date_idx
  on public.immobilier_factures(proprietaire_id, date_limite);
create index immobilier_paiements_proprietaire_date_idx
  on public.immobilier_paiements(proprietaire_id, date_paiement desc);
create index tresorerie_mouvements_source_idx
  on public.tresorerie_mouvements(source_transaction, created_at desc);
create index tresorerie_mouvements_immobilier_owner_idx
  on public.tresorerie_mouvements(immobilier_proprietaire_id, created_at desc)
  where source_transaction = 'IMMOBILIER';

create or replace function app_private.immobilier_autorise_proprietaire(
  p_proprietaire_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and (
    exists (
      select 1 from public.employes e
      where e.auth_user_id = auth.uid() and e.actif is true
        and e.role = 'ADMINISTRATEUR'
    )
    or exists (
      select 1
      from public.employes e
      join public.immobilier_acces_proprietaires a
        on a.proprietaire_id = e.id and a.actif is true
      where e.id = p_proprietaire_id
        and e.auth_user_id = auth.uid()
        and e.actif is true
        and e.role = 'PROPRIETAIRE'
    )
  )
$function$;


revoke all on function app_private.immobilier_autorise_proprietaire(uuid)
  from public, anon;
grant execute on function app_private.immobilier_autorise_proprietaire(uuid)
  to authenticated;

alter table public.immobilier_acces_proprietaires enable row level security;
create policy immobilier_acces_select on public.immobilier_acces_proprietaires
  for select to authenticated
  using (
    exists (
      select 1 from public.employes e
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'ADMINISTRATEUR'
    )
    or (
      proprietaire_id = public.current_employe_id()
      and public.current_employe_role() = 'PROPRIETAIRE'
    )
  );
create policy immobilier_acces_insert on public.immobilier_acces_proprietaires
  for insert to authenticated
  with check (exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif
      and e.role = 'ADMINISTRATEUR'
  ));
create policy immobilier_acces_update on public.immobilier_acces_proprietaires
  for update to authenticated
  using (exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif
      and e.role = 'ADMINISTRATEUR'
  ))
  with check (exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif
      and e.role = 'ADMINISTRATEUR'
  ));

do $policies$
declare
  v_table text;
begin
  foreach v_table in array array[
    'immobilier_immeubles', 'immobilier_logements',
    'immobilier_locataires', 'immobilier_contrats',
    'immobilier_echeances', 'immobilier_factures',
    'immobilier_paiements', 'immobilier_depenses',
    'immobilier_notifications'
  ] loop
    execute format('alter table public.%I enable row level security', v_table);
    execute format(
      'create policy %I on public.%I for select to authenticated using (app_private.immobilier_autorise_proprietaire(proprietaire_id))',
      v_table || '_select', v_table
    );
  end loop;

  foreach v_table in array array[
    'immobilier_immeubles', 'immobilier_logements',
    'immobilier_locataires', 'immobilier_contrats',
    'immobilier_echeances', 'immobilier_factures'
  ] loop
    execute format(
      'create policy %I on public.%I for insert to authenticated with check (app_private.immobilier_autorise_proprietaire(proprietaire_id))',
      v_table || '_insert', v_table
    );
    execute format(
      'create policy %I on public.%I for update to authenticated using (app_private.immobilier_autorise_proprietaire(proprietaire_id)) with check (app_private.immobilier_autorise_proprietaire(proprietaire_id))',
      v_table || '_update', v_table
    );
  end loop;
end
$policies$;

create policy immobilier_notifications_update
  on public.immobilier_notifications for update to authenticated
  using (app_private.immobilier_autorise_proprietaire(proprietaire_id))
  with check (app_private.immobilier_autorise_proprietaire(proprietaire_id));

revoke all on public.immobilier_acces_proprietaires,
  public.immobilier_immeubles, public.immobilier_logements,
  public.immobilier_locataires, public.immobilier_contrats,
  public.immobilier_echeances, public.immobilier_factures,
  public.immobilier_paiements, public.immobilier_depenses,
  public.immobilier_notifications from public, anon, authenticated;
grant select, insert, update on public.immobilier_acces_proprietaires
  to authenticated;
grant select, insert, update on public.immobilier_immeubles,
  public.immobilier_logements, public.immobilier_locataires,
  public.immobilier_contrats, public.immobilier_echeances,
  public.immobilier_factures to authenticated;
grant select on public.immobilier_paiements, public.immobilier_depenses
  to authenticated;
grant select, update on public.immobilier_notifications to authenticated;

create view public.immobilier_v_echeances
with (security_invoker = true)
as
select e.id, e.proprietaire_id, e.contrat_id, e.locataire_id, e.logement_id,
  e.periode_debut, e.periode_fin, e.date_limite, e.montant_attendu,
  coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye,
  greatest(e.montant_attendu - coalesce(sum(
    case p.sens when 'ENTREE' then p.montant else -p.montant end
  ), 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - e.date_limite), 0)
    as jours_retard,
  case
    when e.montant_attendu <= coalesce(sum(
      case p.sens when 'ENTREE' then p.montant else -p.montant end
    ), 0) then 'PAYEE'
    when e.date_limite < (now() at time zone 'Africa/Douala')::date then 'RETARD'
    when coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0) > 0
      then 'PARTIELLE'
    else 'A_VENIR'
  end as statut,
  e.created_at, e.updated_at
from public.immobilier_echeances e
left join public.immobilier_paiements p
  on p.echeance_id = e.id and p.proprietaire_id = e.proprietaire_id
group by e.id;

create view public.immobilier_v_factures
with (security_invoker = true)
as
select f.id, f.proprietaire_id, f.locataire_id, f.logement_id, f.nature,
  f.libelle, f.periode_debut, f.periode_fin, f.date_limite, f.montant,
  f.document_path,
  coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye,
  greatest(f.montant - coalesce(sum(
    case p.sens when 'ENTREE' then p.montant else -p.montant end
  ), 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - f.date_limite), 0)
    as jours_retard,
  case
    when f.montant <= coalesce(sum(
      case p.sens when 'ENTREE' then p.montant else -p.montant end
    ), 0) then 'PAYEE'
    when f.date_limite < (now() at time zone 'Africa/Douala')::date then 'RETARD'
    when coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0) > 0
      then 'PARTIELLE'
    else 'A_VENIR'
  end as statut,
  f.archive, f.created_at, f.updated_at
from public.immobilier_factures f
left join public.immobilier_paiements p
  on p.facture_id = f.id and p.proprietaire_id = f.proprietaire_id
group by f.id;

revoke all on public.immobilier_v_echeances, public.immobilier_v_factures
  from public, anon;
grant select on public.immobilier_v_echeances, public.immobilier_v_factures
  to authenticated;

create function public.generer_echeances_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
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
  if v_role = 'PROPRIETAIRE' then
    if v_proprietaire is not null and v_proprietaire <> v_employe then
      raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
    end if;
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
    serie.date_debut::date,
    (serie.date_debut::date + make_interval(months => serie_info.intervalle_mois)
      - interval '1 day')::date,
    serie.date_debut::date,
    c.loyer_mensuel
  from public.immobilier_contrats c
  cross join lateral generate_series(
    c.premiere_echeance::timestamp,
    least(
      coalesce(c.date_fin, v_aujourd_hui + interval '18 months'),
      v_aujourd_hui + interval '18 months'
    )::timestamp,
    make_interval(months => case c.frequence
      when 'TRIMESTRIELLE' then 3
      when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12
      when 'PERSONNALISEE' then c.intervalle_mois
      else 1
    end)
  ) as serie(date_debut)
  cross join lateral (
    select case c.frequence
      when 'TRIMESTRIELLE' then 3
      when 'SEMESTRIELLE' then 6
      when 'ANNUELLE' then 12
      when 'PERSONNALISEE' then c.intervalle_mois
      else 1
    end as intervalle_mois
  ) as serie_info
  where c.proprietaire_id = v_proprietaire
    and c.statut = 'ACTIF'
    and c.premiere_echeance <= coalesce(c.date_fin, v_aujourd_hui + interval '18 months')
  on conflict (contrat_id, periode_debut) do nothing;
  get diagnostics v_nombre = row_count;
  return v_nombre;
end
$function$;
revoke all on function public.generer_echeances_immobilier(uuid)
  from public, anon;
grant execute on function public.generer_echeances_immobilier(uuid)
  to authenticated;

create function public.enregistrer_paiement_immobilier(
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
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_owner uuid := p_proprietaire_id;
  v_groupe uuid;
  v_compte text;
  v_paiement uuid;
  v_logement uuid;
  v_montant_attendu bigint;
  v_montant_net bigint;
  v_nature_facture text;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' then
    if v_owner is not null and v_owner <> v_employe then
      raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
    end if;
    v_owner := v_employe;
  end if;
  if v_owner is null or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501', message = 'Module immobilier désactivé.';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_paiement is null then
    raise exception using errcode = '22023', message = 'Paiement invalide.';
  end if;
  if p_nature not in ('LOYER','CAUTION','EAU','ELECTRICITE','AUTRE_CHARGE','REMBOURSEMENT')
    or p_sens not in ('ENTREE','SORTIE')
    or (p_nature = 'REMBOURSEMENT') <> (p_sens = 'SORTIE') then
    raise exception using errcode = '22023', message = 'Nature ou sens de paiement invalide.';
  end if;
  if p_mode_paiement not in ('ESPECE','MOMO','ORANGE_MONEY','VIREMENT','AUTRE') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide.';
  end if;
  if p_echeance_id is not null and p_facture_id is not null then
    raise exception using errcode = '22023', message = 'Une échéance ou une facture est requise, pas les deux.';
  end if;
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Justificatif immobilier invalide.';
  end if;
  select p.id into v_paiement
  from public.immobilier_paiements p where p.cle_operation = p_cle_operation;
  if v_paiement is not null then return v_paiement; end if;

  select l.logement_id into v_logement
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = v_owner
    and l.archive is false;
  if not found or v_logement <> p_logement_id then
    raise exception using errcode = '23503', message = 'Locataire ou logement introuvable.';
  end if;

  if p_echeance_id is not null then
    if p_nature <> 'LOYER' or p_sens <> 'ENTREE' then
      raise exception using errcode = '22023', message = 'Nature de paiement incompatible avec le loyer.';
    end if;
    select e.montant_attendu, e.logement_id into v_montant_attendu, v_logement
    from public.immobilier_echeances e
    where e.id = p_echeance_id and e.proprietaire_id = v_owner
      and e.locataire_id = p_locataire_id;
    if not found or v_logement <> p_logement_id then
      raise exception using errcode = '23503', message = 'Échéance introuvable.';
    end if;
    select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)
      into v_montant_net
    from public.immobilier_paiements p
    where p.echeance_id = p_echeance_id and p.proprietaire_id = v_owner;
    if p_montant > greatest(v_montant_attendu - v_montant_net, 0) then
      raise exception using errcode = '22023', message = 'Le paiement dépasse le montant restant.';
    end if;
  end if;
  if p_facture_id is not null then
    select f.nature, f.montant, f.logement_id
      into v_nature_facture, v_montant_attendu, v_logement
    from public.immobilier_factures f
    where f.id = p_facture_id and f.proprietaire_id = v_owner
      and f.locataire_id = p_locataire_id and f.archive is false;
    if not found or v_logement <> p_logement_id or p_sens <> 'ENTREE'
      or p_nature <> v_nature_facture then
      raise exception using errcode = '23503', message = 'Facture introuvable ou incompatible.';
    end if;
    select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)
      into v_montant_net
    from public.immobilier_paiements p
    where p.facture_id = p_facture_id and p.proprietaire_id = v_owner;
    if p_montant > greatest(v_montant_attendu - v_montant_net, 0) then
      raise exception using errcode = '22023', message = 'Le paiement dépasse le montant restant.';
    end if;
  end if;
  if p_sens = 'SORTIE' then
    if p_remboursement_de is null then
      raise exception using errcode = '22023', message = 'Le paiement remboursé est requis.';
    end if;
    select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)
      into v_montant_net
    from public.immobilier_paiements p
    where (p.id = p_remboursement_de or p.remboursement_de = p_remboursement_de)
      and p.proprietaire_id = v_owner;
    if p_montant > v_montant_net then
      raise exception using errcode = '22023', message = 'Le remboursement dépasse le montant encaissé.';
    end if;
  end if;

  select e.groupe_id into v_groupe from public.employes e
  where e.id = v_owner and e.role = 'PROPRIETAIRE' and e.actif;
  if v_groupe is null then
    raise exception using errcode = '42501', message = 'Le propriétaire doit être actif et rattaché à un groupe.';
  end if;
  v_compte := case p_mode_paiement
    when 'ESPECE' then 'ESPECE'
    when 'VIREMENT' then 'BANQUE'
    when 'AUTRE' then 'AUTRE'
    else 'MOMO'
  end;

  insert into public.immobilier_paiements (
    cle_operation, proprietaire_id, locataire_id, logement_id,
    echeance_id, facture_id, remboursement_de, nature, sens, montant,
    date_paiement, periode_debut, periode_fin, mode_paiement,
    reference_transaction, justificatif_path, observations, cree_par
  ) values (
    p_cle_operation, v_owner, p_locataire_id, p_logement_id,
    p_echeance_id, p_facture_id, p_remboursement_de, p_nature, p_sens, p_montant,
    p_date_paiement, p_periode_debut, p_periode_fin, p_mode_paiement,
    nullif(btrim(p_reference_transaction), ''), p_justificatif_path,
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
    nullif(btrim(p_reference_transaction), ''), 'IMMOBILIER', v_owner, v_paiement
  );
  return v_paiement;
end
$function$;

-- Permissions differ by profile: managers may inspect occupancy/status and
-- upload bills, while financial rows remain owner/admin only.
create or replace function app_private.immobilier_autorise_proprietaire(
  p_proprietaire_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and (
    exists (
      select 1 from public.employes e
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'ADMINISTRATEUR'
    )
    or exists (
      select 1
      from public.employes owner_profile
      join public.immobilier_acces_proprietaires access
        on access.proprietaire_id = owner_profile.id and access.actif
      join public.employes current_profile
        on current_profile.auth_user_id = auth.uid() and current_profile.actif
      where owner_profile.id = p_proprietaire_id
        and owner_profile.role = 'PROPRIETAIRE'
        and owner_profile.actif
        and (
          (current_profile.role = 'PROPRIETAIRE'
            and current_profile.id = owner_profile.id)
          or (current_profile.role = 'GESTIONNAIRE'
            and current_profile.groupe_id is not null
            and current_profile.groupe_id = owner_profile.groupe_id)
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
    or exists (select 1 from public.employes e
      join public.immobilier_acces_proprietaires a
        on a.proprietaire_id = e.id and a.actif
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'PROPRIETAIRE' and e.id = p_proprietaire_id)
  )
$function$;

create or replace function app_private.immobilier_peut_facturer(
  p_proprietaire_id uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select app_private.immobilier_peut_gerer(p_proprietaire_id)
    or (
      public.current_employe_role() = 'GESTIONNAIRE'
      and app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    )
$function$;

create or replace function app_private.immobilier_chemin_autorise(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select exists (
    select 1 from public.employes e
    where e.id::text = split_part(coalesce(p_name, ''), '/', 1)
      and app_private.immobilier_autorise_proprietaire(e.id)
  )
$function$;

revoke all on function app_private.immobilier_autorise_proprietaire(uuid),
  app_private.immobilier_peut_gerer(uuid),
  app_private.immobilier_peut_facturer(uuid),
  app_private.immobilier_chemin_autorise(text) from public, anon;
grant execute on function app_private.immobilier_autorise_proprietaire(uuid),
  app_private.immobilier_peut_gerer(uuid),
  app_private.immobilier_peut_facturer(uuid),
  app_private.immobilier_chemin_autorise(text) to authenticated;

drop policy if exists immobilier_acces_select on public.immobilier_acces_proprietaires;
create policy immobilier_acces_select on public.immobilier_acces_proprietaires
for select to authenticated using (
  exists (select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif
      and e.role = 'ADMINISTRATEUR')
  or proprietaire_id = public.current_employe_id()
);

do $immobilier_rls$
declare v_table text;
begin
  foreach v_table in array array[
    'immobilier_immeubles', 'immobilier_logements',
    'immobilier_locataires', 'immobilier_contrats', 'immobilier_factures',
    'immobilier_notifications'
  ] loop
    execute format('drop policy if exists %I on public.%I', v_table || '_select', v_table);
    execute format(
      'create policy %I on public.%I for select to authenticated using (app_private.immobilier_autorise_proprietaire(proprietaire_id))',
      v_table || '_select', v_table
    );
  end loop;

  foreach v_table in array array[
    'immobilier_immeubles', 'immobilier_logements',
    'immobilier_locataires', 'immobilier_contrats'
  ] loop
    execute format('drop policy if exists %I on public.%I', v_table || '_insert', v_table);
    execute format('drop policy if exists %I on public.%I', v_table || '_update', v_table);
    execute format(
      'create policy %I on public.%I for insert to authenticated with check (app_private.immobilier_peut_gerer(proprietaire_id))',
      v_table || '_insert', v_table
    );
    execute format(
      'create policy %I on public.%I for update to authenticated using (app_private.immobilier_peut_gerer(proprietaire_id)) with check (app_private.immobilier_peut_gerer(proprietaire_id))',
      v_table || '_update', v_table
    );
  end loop;
end
$immobilier_rls$;

drop policy if exists immobilier_factures_insert on public.immobilier_factures;
drop policy if exists immobilier_factures_update on public.immobilier_factures;
create policy immobilier_factures_insert on public.immobilier_factures
for insert to authenticated
with check (app_private.immobilier_peut_facturer(proprietaire_id));
create policy immobilier_factures_update on public.immobilier_factures
for update to authenticated
using (app_private.immobilier_peut_facturer(proprietaire_id))
with check (app_private.immobilier_peut_facturer(proprietaire_id));

drop policy if exists immobilier_notifications_update on public.immobilier_notifications;
create policy immobilier_notifications_update on public.immobilier_notifications
for update to authenticated
using (app_private.immobilier_autorise_proprietaire(proprietaire_id))
with check (app_private.immobilier_autorise_proprietaire(proprietaire_id));

alter table public.immobilier_echeances enable row level security;
drop policy if exists immobilier_echeances_select on public.immobilier_echeances;
create policy immobilier_echeances_select on public.immobilier_echeances
for select to authenticated
using (app_private.immobilier_peut_gerer(proprietaire_id));
alter table public.immobilier_paiements enable row level security;
drop policy if exists immobilier_paiements_select on public.immobilier_paiements;
create policy immobilier_paiements_select on public.immobilier_paiements
for select to authenticated
using (app_private.immobilier_peut_gerer(proprietaire_id));
alter table public.immobilier_depenses enable row level security;
drop policy if exists immobilier_depenses_select on public.immobilier_depenses;
create policy immobilier_depenses_select on public.immobilier_depenses
for select to authenticated
using (app_private.immobilier_peut_gerer(proprietaire_id));

revoke all on public.immobilier_acces_proprietaires,
  public.immobilier_immeubles, public.immobilier_logements,
  public.immobilier_locataires, public.immobilier_contrats,
  public.immobilier_echeances, public.immobilier_factures,
  public.immobilier_paiements, public.immobilier_depenses,
  public.immobilier_notifications from public, anon, authenticated;
grant select, insert, update on public.immobilier_acces_proprietaires
  to authenticated;
grant select, insert, update on public.immobilier_immeubles,
  public.immobilier_logements, public.immobilier_locataires,
  public.immobilier_contrats to authenticated;
grant select, insert, update on public.immobilier_factures to authenticated;
grant select on public.immobilier_echeances, public.immobilier_paiements,
  public.immobilier_depenses to authenticated;
grant select, update on public.immobilier_notifications to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'immobilier-documents', 'immobilier-documents', false, 15728640,
  array['application/pdf','image/jpeg','image/png','image/webp']
)
on conflict (id) do update set public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists immobilier_storage_read on storage.objects;
drop policy if exists immobilier_storage_insert on storage.objects;
drop policy if exists immobilier_storage_update on storage.objects;
drop policy if exists immobilier_storage_delete on storage.objects;
create policy immobilier_storage_read on storage.objects
for select to authenticated using (
  bucket_id = 'immobilier-documents'
  and app_private.immobilier_chemin_autorise(name)
);
create policy immobilier_storage_insert on storage.objects
for insert to authenticated with check (
  bucket_id = 'immobilier-documents'
  and app_private.immobilier_chemin_autorise(name)
);
create policy immobilier_storage_update on storage.objects
for update to authenticated using (
  bucket_id = 'immobilier-documents'
  and app_private.immobilier_chemin_autorise(name)
) with check (
  bucket_id = 'immobilier-documents'
  and app_private.immobilier_chemin_autorise(name)
);
create policy immobilier_storage_delete on storage.objects
for delete to authenticated using (
  bucket_id = 'immobilier-documents'
  and app_private.immobilier_chemin_autorise(name)
);

create or replace function public.definir_acces_immobilier(
  p_proprietaire_id uuid,
  p_actif boolean
)
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'ADMINISTRATEUR' then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur.';
  end if;
  if not exists (select 1 from public.employes e
    where e.id = p_proprietaire_id and e.role = 'PROPRIETAIRE' and e.actif) then
    raise exception using errcode = '22023', message = 'Propriétaire actif introuvable.';
  end if;
  insert into public.immobilier_acces_proprietaires (
    proprietaire_id, actif, modifie_par, updated_at
  ) values (p_proprietaire_id, p_actif, auth.uid(), now())
  on conflict (proprietaire_id) do update set
    actif = excluded.actif, modifie_par = excluded.modifie_par,
    updated_at = excluded.updated_at;
end
$function$;
revoke all on function public.definir_acces_immobilier(uuid, boolean)
  from public, anon;
grant execute on function public.definir_acces_immobilier(uuid, boolean)
  to authenticated;

create or replace function public.immobilier_proprietaires_accessibles()
returns table (
  proprietaire_id uuid,
  nom text,
  actif_module boolean,
  groupe_id uuid
)
language plpgsql stable security definer set search_path = ''
as $function$
declare v_role text := public.current_employe_role();
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('ADMINISTRATEUR','PROPRIETAIRE','GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Accès immobilier requis.';
  end if;
  return query
  select e.id, concat_ws(' ', e.prenom, e.nom), coalesce(a.actif, false), e.groupe_id
  from public.employes e
  left join public.immobilier_acces_proprietaires a on a.proprietaire_id = e.id
  where e.role = 'PROPRIETAIRE' and e.actif
    and (
      v_role = 'ADMINISTRATEUR'
      or (v_role = 'PROPRIETAIRE' and e.id = public.current_employe_id()
        and coalesce(a.actif, false))
      or (v_role = 'GESTIONNAIRE' and e.groupe_id = app_private.mon_groupe()
        and coalesce(a.actif, false))
    )
  order by e.prenom, e.nom;
end
$function$;
revoke all on function public.immobilier_proprietaires_accessibles()
  from public, anon;
grant execute on function public.immobilier_proprietaires_accessibles()
  to authenticated;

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
  with paiements_nets as (
    select p.echeance_id, p.proprietaire_id,
      sum(case p.sens when 'ENTREE' then p.montant else -p.montant end)::bigint as net
    from public.immobilier_paiements p
    where p.echeance_id is not null
    group by p.echeance_id, p.proprietaire_id
  ), suivi as (
    select e.proprietaire_id, e.locataire_id,
      max(e.date_limite) filter (
        where e.date_limite >= (now() at time zone 'Africa/Douala')::date
      ) as prochaine,
      max(((now() at time zone 'Africa/Douala')::date - e.date_limite))
        filter (where e.date_limite < (now() at time zone 'Africa/Douala')::date
          and e.montant_attendu > coalesce(p.net, 0)) as retard
    from public.immobilier_echeances e
    left join paiements_nets p on p.echeance_id = e.id
      and p.proprietaire_id = e.proprietaire_id
    group by e.proprietaire_id, e.locataire_id
  )
  select l.proprietaire_id, l.id, concat_ws(' ', l.prenom, l.nom),
    i.nom, g.reference,
    case when s.retard is not null then 'RETARD' else 'EN_REGLE' end,
    coalesce(s.retard, 0)::integer, s.prochaine
  from public.immobilier_locataires l
  join public.immobilier_logements g on g.id = l.logement_id
    and g.proprietaire_id = l.proprietaire_id
  join public.immobilier_immeubles i on i.id = g.immeuble_id
    and i.proprietaire_id = g.proprietaire_id
  left join suivi s on s.proprietaire_id = l.proprietaire_id
    and s.locataire_id = l.id
  where l.archive is false
    and app_private.immobilier_autorise_proprietaire(l.proprietaire_id)
  order by (s.retard is not null) desc, s.retard desc nulls last,
    l.nom, l.prenom;
end
$function$;
revoke all on function public.immobilier_resume_gestionnaire()
  from public, anon;
grant execute on function public.immobilier_resume_gestionnaire()
  to authenticated;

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
  v_montant_attendu bigint;
  v_montant_net bigint;
  v_nature_facture text;
  v_original public.immobilier_paiements%rowtype;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Accès financier immobilier requis.';
  end if;
  if v_role = 'PROPRIETAIRE' then
    if v_owner is not null and v_owner <> v_employe then
      raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
    end if;
    v_owner := v_employe;
  end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Module immobilier désactivé.';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_paiement is null then
    raise exception using errcode = '22023', message = 'Paiement invalide.';
  end if;
  if p_mode_paiement not in ('ESPECE','MOMO','ORANGE_MONEY','VIREMENT','AUTRE') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide.';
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
  select e.groupe_id into v_groupe from public.employes e
  where e.id = v_owner and e.role = 'PROPRIETAIRE' and e.actif;
  if v_groupe is null then
    raise exception using errcode = '42501', message = 'Le propriétaire doit être actif et rattaché à un groupe.';
  end if;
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
    nullif(btrim(p_reference_transaction), ''), p_justificatif_path,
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
    nullif(btrim(p_reference_transaction), ''), 'IMMOBILIER', v_owner, v_paiement
  );
  return v_paiement;
end
$function$;
revoke all on function public.enregistrer_paiement_immobilier(
  uuid, uuid, uuid, uuid, uuid, uuid, text, text, bigint, date, date, date,
  text, text, text, text, uuid
) from public, anon;
grant execute on function public.enregistrer_paiement_immobilier(
  uuid, uuid, uuid, uuid, uuid, uuid, text, text, bigint, date, date, date,
  text, text, text, text, uuid
) to authenticated;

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
  if v_role = 'PROPRIETAIRE' then v_owner := v_employee; end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner)
    or p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_date_depense is null or nullif(btrim(p_description), '') is null then
    raise exception using errcode = '22023', message = 'Dépense immobilière invalide.';
  end if;
  if p_mode_paiement not in ('ESPECE','MOMO','ORANGE_MONEY','VIREMENT','AUTRE') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide.';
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
  select e.groupe_id into v_group from public.employes e
  where e.id = v_owner and e.role = 'PROPRIETAIRE' and e.actif;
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
revoke all on function public.enregistrer_depense_immobiliere(
  uuid, uuid, uuid, uuid, text, text, bigint, date, text, text, text, text
) from public, anon;
grant execute on function public.enregistrer_depense_immobiliere(
  uuid, uuid, uuid, uuid, text, text, bigint, date, text, text, text, text
) to authenticated;

drop policy if exists immobilier_contrats_select on public.immobilier_contrats;
create policy immobilier_contrats_select on public.immobilier_contrats
for select to authenticated
using (app_private.immobilier_peut_gerer(proprietaire_id));
drop policy if exists immobilier_factures_update on public.immobilier_factures;
create policy immobilier_factures_update on public.immobilier_factures
for update to authenticated
using (app_private.immobilier_peut_gerer(proprietaire_id))
with check (app_private.immobilier_peut_gerer(proprietaire_id));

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
    coalesce(c.cree_le, m.created_at at time zone 'UTC'),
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
    and (p_debut is null or (coalesce(c.cree_le, m.created_at at time zone 'UTC')
      at time zone 'Africa/Douala')::date >= p_debut)
    and (p_fin is null or (coalesce(c.cree_le, m.created_at at time zone 'UTC')
      at time zone 'Africa/Douala')::date <= p_fin)
    and (p_compte is null or p_compte in (m.compte_source_type, m.compte_dest_type))
    and (p_type is null or m.type = p_type)
    and (p_mode_paiement is null or ip.mode_paiement = p_mode_paiement)
    and (p_immeuble_id is null or i.id = p_immeuble_id)
    and (p_logement_id is null or u.id = p_logement_id)
    and (p_locataire_id is null or l.id = p_locataire_id)
    and (p_nature is null or ip.nature = p_nature)
  order by coalesce(c.cree_le, m.created_at at time zone 'UTC') desc, m.id desc
  limit p_limite;
end
$function$;
revoke all on function public.obtenir_historique_tresorerie(
  integer, text, date, date, text, text, text, uuid, uuid, uuid, text
) from public, anon;
grant execute on function public.obtenir_historique_tresorerie(
  integer, text, date, date, text, text, text, uuid, uuid, uuid, text
) to authenticated;

create or replace function public.obtenir_mouvements_ca()
returns table (id uuid, created_at timestamptz, total bigint)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select m.id, coalesce(c.cree_le, m.created_at at time zone 'UTC'),
    case m.type when 'VERSEMENT' then m.montant else -m.montant end
  from public.tresorerie_mouvements m
  left join public.commandes_vente c on c.id = m.commande_id
  where m.type in ('VERSEMENT', 'RETRAIT')
    and m.source_transaction = 'COMMERCE'
    and app_private.groupe_visible(m.groupe_id)
  union all
  select v.id, coalesce(c.cree_le, v.created_at), v.total::bigint
  from public.ventes v
  left join public.commandes_vente c on c.id = v.commande_vente_id
  where v.annulee_le is null
    and app_private.groupe_visible(coalesce(
      c.groupe_id, app_private.groupe_employe(v.vendeuse_id)))
    and (v.commande_vente_id is null or not exists (
      select 1 from public.tresorerie_mouvements m
      where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
        and m.source_transaction = 'COMMERCE'));
end
$function$;
revoke all on function public.obtenir_mouvements_ca() from public, anon;
grant execute on function public.obtenir_mouvements_ca() to authenticated;

create or replace function app_private.generer_notifications_immobilier()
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
    'ECHEANCE', e.id, e.date_limite,
    case when e.date_limite < v_today then 'Loyer en retard'
      when e.date_limite = v_today then 'Loyer à échéance aujourd’hui'
      else 'Échéance de loyer à venir' end,
    format('Échéance du %s pour %s %s.', e.date_limite, l.prenom, l.nom)
  from public.immobilier_echeances e
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = e.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = e.locataire_id
    and l.proprietaire_id = e.proprietaire_id
  where e.date_limite <= v_today + 7
    and not exists (
      select 1 from public.immobilier_paiements p
      where p.echeance_id = e.id and p.proprietaire_id = e.proprietaire_id
      group by p.echeance_id
      having sum(case p.sens when 'ENTREE' then p.montant else -p.montant end)
        >= e.montant_attendu
    )
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
    do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;
  insert into public.immobilier_notifications (
    proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
  )
  select c.proprietaire_id, 'CONTRAT_30J', 'CONTRAT', c.id, c.date_fin,
    'Contrat à renouveler',
    format('Le contrat de %s %s arrive à échéance le %s.',
      l.prenom, l.nom, c.date_fin)
  from public.immobilier_contrats c
  join public.immobilier_acces_proprietaires a
    on a.proprietaire_id = c.proprietaire_id and a.actif
  join public.immobilier_locataires l on l.id = c.locataire_id
    and l.proprietaire_id = c.proprietaire_id
  where c.statut = 'ACTIF' and c.date_fin between v_today and v_today + 30
  on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
    do nothing;
  get diagnostics v_rows = row_count;
  return v_count + v_rows;
end
$function$;
revoke all on function app_private.generer_notifications_immobilier()
  from public, anon, authenticated;

do $cron$
begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job
    where jobname = 'immobilier-alertes-quotidiennes';
    perform cron.schedule(
      'immobilier-alertes-quotidiennes', '10 0 * * *',
      'select app_private.generer_notifications_immobilier()'
    );
  end if;
end
$cron$;
