create table if not exists public.simulations_objectif (
  id uuid primary key default gen_random_uuid(),
  cree_par uuid not null references public.employes (id) on delete restrict,
  objectif_id uuid references public.objectifs_ca (id) on delete set null,
  montant_cible integer not null check (montant_cible > 0),
  debut date not null,
  fin date not null,
  cout_achat_total bigint not null check (cout_achat_total >= 0),
  revenu_prevu_total bigint not null check (revenu_prevu_total >= 0),
  quantite_totale integer not null check (quantite_totale >= 0),
  created_at timestamptz not null default now(),
  check (fin >= debut)
);

create index if not exists simulations_objectif_owner_date_idx
  on public.simulations_objectif (cree_par, created_at desc);

create table if not exists public.simulations_objectif_lignes (
  id uuid primary key default gen_random_uuid(),
  simulation_id uuid not null
    references public.simulations_objectif (id) on delete cascade,
  article_id uuid references public.articles (id) on delete set null,
  code text not null,
  produit text not null,
  image_url text,
  prix_achat integer not null check (prix_achat >= 0),
  prix_vente integer not null check (prix_vente > 0),
  stock integer not null check (stock >= 0),
  part_cible integer not null check (part_cible >= 0),
  quantite integer not null check (quantite >= 0),
  par_semaine numeric(12, 2) not null check (par_semaine >= 0),
  a_commander integer not null check (a_commander >= 0),
  cout_total bigint not null check (cout_total >= 0),
  revenu_prevu bigint not null check (revenu_prevu >= 0),
  unique (simulation_id, code)
);

create index if not exists simulations_objectif_lignes_parent_idx
  on public.simulations_objectif_lignes (simulation_id, produit);

alter table public.simulations_objectif enable row level security;
alter table public.simulations_objectif_lignes enable row level security;
revoke all on public.simulations_objectif,
  public.simulations_objectif_lignes from public, anon, authenticated;
grant select on public.simulations_objectif,
  public.simulations_objectif_lignes to authenticated;

drop policy if exists simulations_objectif_owner_access
  on public.simulations_objectif;
create policy simulations_objectif_owner_access
  on public.simulations_objectif for select to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');

drop policy if exists simulations_objectif_lignes_owner_access
  on public.simulations_objectif_lignes;
create policy simulations_objectif_lignes_owner_access
  on public.simulations_objectif_lignes for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    and exists (
      select 1
      from public.simulations_objectif as s
      where s.id = simulations_objectif_lignes.simulation_id
    )
  );

create or replace function public.enregistrer_simulation_objectif(
  p_objectif_id uuid,
  p_montant_cible integer,
  p_debut date,
  p_fin date,
  p_cout_achat_total bigint,
  p_revenu_prevu_total bigint,
  p_quantite_totale integer,
  p_lignes jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_simulation_id uuid;
  v_ligne jsonb;
  v_prix_achat integer;
  v_prix_vente integer;
  v_stock integer;
  v_part_cible integer;
  v_quantite integer;
  v_par_semaine numeric(12, 2);
  v_a_commander integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0
    or p_debut is null or p_fin is null or p_fin < p_debut
    or p_cout_achat_total is null or p_cout_achat_total < 0
    or p_revenu_prevu_total is null or p_revenu_prevu_total < 0
    or p_quantite_totale is null or p_quantite_totale < 0 then
    raise exception using errcode = '22023',
      message = 'Résultat de simulation invalide';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'La liste des articles est invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023',
      message = 'La simulation doit contenir au moins un article';
  end if;

  insert into public.simulations_objectif (
    cree_par, objectif_id, montant_cible, debut, fin, cout_achat_total,
    revenu_prevu_total, quantite_totale
  ) values (
    public.current_employe_id(), p_objectif_id, p_montant_cible, p_debut, p_fin,
    p_cout_achat_total, p_revenu_prevu_total, p_quantite_totale
  ) returning id into v_simulation_id;

  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    v_prix_achat := nullif(v_ligne ->> 'prix_achat', '')::integer;
    v_prix_vente := nullif(v_ligne ->> 'prix_vente', '')::integer;
    v_stock := nullif(v_ligne ->> 'stock', '')::integer;
    v_part_cible := nullif(v_ligne ->> 'part_cible', '')::integer;
    v_quantite := nullif(v_ligne ->> 'quantite', '')::integer;
    v_par_semaine := nullif(v_ligne ->> 'par_semaine', '')::numeric;
    v_a_commander := nullif(v_ligne ->> 'a_commander', '')::integer;

    if nullif(btrim(v_ligne ->> 'code'), '') is null
      or nullif(btrim(v_ligne ->> 'produit'), '') is null
      or v_prix_achat is null or v_prix_achat < 0
      or v_prix_vente is null or v_prix_vente <= 0
      or v_stock is null or v_stock < 0
      or v_part_cible is null or v_part_cible < 0
      or v_quantite is null or v_quantite < 0
      or v_par_semaine is null or v_par_semaine < 0
      or v_a_commander is null or v_a_commander < 0 then
      raise exception using errcode = '22023',
        message = 'Ligne de simulation invalide';
    end if;

    insert into public.simulations_objectif_lignes (
      simulation_id, article_id, code, produit, image_url, prix_achat,
      prix_vente, stock, part_cible, quantite, par_semaine, a_commander,
      cout_total, revenu_prevu
    ) values (
      v_simulation_id,
      nullif(v_ligne ->> 'article_id', '')::uuid,
      btrim(v_ligne ->> 'code'),
      btrim(v_ligne ->> 'produit'),
      nullif(btrim(coalesce(v_ligne ->> 'image_url', '')), ''),
      v_prix_achat,
      v_prix_vente,
      v_stock,
      v_part_cible,
      v_quantite,
      v_par_semaine,
      v_a_commander,
      v_prix_achat::bigint * v_quantite,
      v_prix_vente::bigint * v_quantite
    );
  end loop;

  return v_simulation_id;
end
$function$;

create or replace function public.supprimer_simulation_objectif(
  p_simulation_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  delete from public.simulations_objectif where id = p_simulation_id;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable';
  end if;
end
$function$;

revoke all on function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) to authenticated;

revoke all on function public.supprimer_simulation_objectif(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_simulation_objectif(uuid)
  to authenticated;

create table if not exists public.demandes_approvisionnement (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  article_id uuid not null references public.articles (id) on delete restrict,
  employe_id uuid not null references public.employes (id) on delete restrict,
  quantite integer not null check (quantite > 0),
  statut text not null default 'A_VALIDER'
    check (statut in ('A_VALIDER', 'APPROUVEE', 'REFUSEE')),
  motif text,
  approuve_par uuid references public.employes (id) on delete set null,
  traitee_le timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists demandes_approvisionnement_status_idx
  on public.demandes_approvisionnement (statut, created_at desc);
create index if not exists demandes_approvisionnement_employee_idx
  on public.demandes_approvisionnement (employe_id, created_at desc);

create table if not exists public.notifications_approvisionnement (
  id uuid primary key default gen_random_uuid(),
  demande_id uuid not null
    references public.demandes_approvisionnement (id) on delete cascade,
  employe_id uuid not null references public.employes (id) on delete cascade,
  message text not null,
  created_at timestamptz not null default now(),
  notifie_le timestamptz,
  lue_le timestamptz
);

create index if not exists notifications_approvisionnement_employee_idx
  on public.notifications_approvisionnement (employe_id, created_at desc)
  where lue_le is null;

alter table public.demandes_approvisionnement enable row level security;
alter table public.notifications_approvisionnement enable row level security;
revoke all on public.demandes_approvisionnement,
  public.notifications_approvisionnement from public, anon, authenticated;
grant select on public.demandes_approvisionnement,
  public.notifications_approvisionnement to authenticated;

drop policy if exists demandes_approvisionnement_read_owner_or_self
  on public.demandes_approvisionnement;
create policy demandes_approvisionnement_read_owner_or_self
  on public.demandes_approvisionnement for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or employe_id = public.current_employe_id()
  );

drop policy if exists notifications_approvisionnement_read_owner_or_self
  on public.notifications_approvisionnement;
create policy notifications_approvisionnement_read_owner_or_self
  on public.notifications_approvisionnement for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or employe_id = public.current_employe_id()
  );

create or replace function public.demander_approvisionnement(
  p_code text,
  p_quantite integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_article public.articles%rowtype;
  v_demande public.demandes_approvisionnement%rowtype;
  v_reference text;
begin
  if public.current_employe_role() is distinct from 'GESTIONNAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au gestionnaire';
  end if;
  if p_quantite is null or p_quantite <= 0 then
    raise exception using errcode = '22023',
      message = 'La quantité doit être positive';
  end if;

  select a.* into v_article
  from public.articles as a
  where a.code = btrim(p_code) and a.actif is true;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  v_reference := 'APP-' || to_char(clock_timestamp(), 'YYMMDDHH24MISS')
    || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 4));
  insert into public.demandes_approvisionnement (
    reference, article_id, employe_id, quantite
  ) values (
    v_reference, v_article.id, v_employe_id, p_quantite
  ) returning * into v_demande;

  insert into public.notifications_approvisionnement (
    demande_id, employe_id, message
  )
  select v_demande.id, e.id,
    format('Demande %s : %s unités de %s à confirmer.', v_reference,
      p_quantite, v_article.nom)
  from public.employes as e
  where e.actif is true and e.role = 'PROPRIETAIRE';

  return jsonb_build_object(
    'id', v_demande.id,
    'reference', v_demande.reference,
    'statut', v_demande.statut
  );
end
$function$;

create or replace function public.get_demandes_approvisionnement()
returns table (
  id uuid,
  reference text,
  article_id uuid,
  code text,
  produit text,
  quantite integer,
  statut text,
  motif text,
  demandeur text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    d.id,
    d.reference,
    d.article_id,
    a.code,
    a.nom,
    d.quantite,
    d.statut,
    d.motif,
    e.prenom,
    d.created_at
  from public.demandes_approvisionnement as d
  join public.articles as a on a.id = d.article_id
  join public.employes as e on e.id = d.employe_id
  where public.current_employe_role() = 'PROPRIETAIRE'
    or d.employe_id = public.current_employe_id()
  order by d.created_at desc
$function$;

create or replace function public.decider_demande_approvisionnement(
  p_demande_id uuid,
  p_approuver boolean,
  p_fournisseur text default null,
  p_motif text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
  v_article public.articles%rowtype;
  v_employe public.employes%rowtype;
  v_resultat jsonb;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if not p_approuver and nullif(btrim(p_motif), '') is null then
    raise exception using errcode = '22023',
      message = 'Un motif de refus est obligatoire';
  end if;
  if p_approuver and nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023',
      message = 'Indiquez le fournisseur pour confirmer la réception';
  end if;

  select d.* into v_demande
  from public.demandes_approvisionnement as d
  where d.id = p_demande_id
  for update;
  if v_demande.id is null or v_demande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Cette demande a déjà été traitée';
  end if;

  select a.* into v_article
  from public.articles as a
  where a.id = v_demande.article_id and a.actif is true
  for update;
  select e.* into v_employe
  from public.employes as e
  where e.id = v_demande.employe_id;
  if v_article.id is null or v_employe.id is null then
    raise exception using errcode = 'P0002',
      message = 'Article ou demandeur introuvable';
  end if;

  if p_approuver then
    v_resultat := public.enregistrer_approvisionnement(
      v_article.code,
      v_demande.quantite,
      btrim(p_fournisseur),
      to_char(current_date, 'DD/MM/YYYY'),
      null,
      null
    );
    update public.demandes_approvisionnement
    set statut = 'APPROUVEE',
        approuve_par = public.current_employe_id(),
        traitee_le = now()
    where id = v_demande.id;
  else
    update public.demandes_approvisionnement
    set statut = 'REFUSEE',
        motif = btrim(p_motif),
        approuve_par = public.current_employe_id(),
        traitee_le = now()
    where id = v_demande.id;
  end if;

  insert into public.notifications_approvisionnement (
    demande_id, employe_id, message
  ) values (
    v_demande.id,
    v_demande.employe_id,
    case when p_approuver
      then format('Demande %s approuvée : %s unités de %s sont en stock.',
        v_demande.reference, v_demande.quantite, v_article.nom)
      else format('Demande %s refusée : %s', v_demande.reference, btrim(p_motif))
    end
  );

  return jsonb_build_object(
    'id', v_demande.id,
    'reference', v_demande.reference,
    'statut', case when p_approuver then 'APPROUVEE' else 'REFUSEE' end,
    'article', v_article.nom,
    'quantite', v_demande.quantite,
    'stock', case when p_approuver
      then (v_resultat ->> 'quantite')::integer
      else v_article.quantite
    end
  );
end
$function$;

create or replace function public.get_notifications_approvisionnement()
returns table (
  id uuid,
  demande_id uuid,
  message text,
  notifie_le timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select n.id, n.demande_id, n.message, n.notifie_le
  from public.notifications_approvisionnement as n
  where n.employe_id = public.current_employe_id()
    and n.lue_le is null
  order by n.created_at
$function$;

create or replace function public.marquer_notification_approvisionnement(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Session invalide';
  end if;
  update public.notifications_approvisionnement
  set notifie_le = coalesce(notifie_le, now()), lue_le = now()
  where id = p_notification_id
    and employe_id = public.current_employe_id();
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable';
  end if;
end
$function$;

revoke all on function public.demander_approvisionnement(text, integer)
  from public, anon, authenticated;
revoke all on function public.get_demandes_approvisionnement()
  from public, anon, authenticated;
revoke all on function public.decider_demande_approvisionnement(
  uuid, boolean, text, text
) from public, anon, authenticated;
revoke all on function public.get_notifications_approvisionnement()
  from public, anon, authenticated;
revoke all on function public.marquer_notification_approvisionnement(uuid)
  from public, anon, authenticated;
grant execute on function public.demander_approvisionnement(text, integer)
  to authenticated;
grant execute on function public.get_demandes_approvisionnement()
  to authenticated;
grant execute on function public.decider_demande_approvisionnement(
  uuid, boolean, text, text
) to authenticated;
grant execute on function public.get_notifications_approvisionnement()
  to authenticated;
grant execute on function public.marquer_notification_approvisionnement(uuid)
  to authenticated;

create table if not exists public.demandes_reimpression_etiquette (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles (id) on delete restrict,
  demandeur_id uuid not null references public.employes (id) on delete restrict,
  destinataire_id uuid not null references public.employes (id) on delete restrict,
  code text not null,
  produit text not null,
  image_url text,
  statut text not null default 'A_IMPRIMER'
    check (statut in ('A_IMPRIMER', 'TERMINEE')),
  created_at timestamptz not null default now(),
  notifie_le timestamptz,
  terminee_le timestamptz
);

create index if not exists demandes_reimpression_destinataire_idx
  on public.demandes_reimpression_etiquette (destinataire_id, created_at desc)
  where statut = 'A_IMPRIMER';

alter table public.demandes_reimpression_etiquette enable row level security;
revoke all on public.demandes_reimpression_etiquette
  from public, anon, authenticated;
grant select on public.demandes_reimpression_etiquette to authenticated;

drop policy if exists demandes_reimpression_owner_or_recipient
  on public.demandes_reimpression_etiquette;
create policy demandes_reimpression_owner_or_recipient
  on public.demandes_reimpression_etiquette for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or destinataire_id = public.current_employe_id()
  );

create or replace function public.demander_reimpression_etiquette(
  p_code text,
  p_destinataire_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_destinataire uuid;
  v_article public.articles%rowtype;
  v_demande public.demandes_reimpression_etiquette%rowtype;
begin
  if v_employe_id is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire ou au gestionnaire';
  end if;
  select a.* into v_article
  from public.articles as a
  where a.code = btrim(p_code) and a.actif is true;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  if v_role = 'PROPRIETAIRE' then
    if p_destinataire_id is null then
      raise exception using errcode = '22023',
        message = 'Choisissez un gestionnaire destinataire';
    end if;
    if not exists (
      select 1 from public.employes as e
      where e.id = p_destinataire_id
        and e.role = 'GESTIONNAIRE' and e.actif is true
    ) then
      raise exception using errcode = '22023',
        message = 'Le destinataire doit être un gestionnaire actif';
    end if;
    v_destinataire := p_destinataire_id;
  else
    v_destinataire := v_employe_id;
  end if;

  insert into public.demandes_reimpression_etiquette (
    article_id, demandeur_id, destinataire_id, code, produit, image_url
  ) values (
    v_article.id, v_employe_id, v_destinataire, v_article.code, v_article.nom,
    v_article.image_url
  ) returning * into v_demande;

  return jsonb_build_object(
    'id', v_demande.id,
    'code', v_demande.code,
    'produit', v_demande.produit,
    'destinataire_id', v_demande.destinataire_id,
    'statut', v_demande.statut
  );
end
$function$;

create or replace function public.get_demandes_reimpression_etiquette()
returns table (
  id uuid,
  article_id uuid,
  demandeur_id uuid,
  destinataire_id uuid,
  code text,
  produit text,
  image_url text,
  statut text,
  created_at timestamptz,
  notifie_le timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    d.id, d.article_id, d.demandeur_id, d.destinataire_id, d.code,
    d.produit, d.image_url, d.statut, d.created_at, d.notifie_le
  from public.demandes_reimpression_etiquette as d
  where public.current_employe_role() = 'PROPRIETAIRE'
    or d.destinataire_id = public.current_employe_id()
  order by d.created_at desc
$function$;

create or replace function public.marquer_notification_reimpression(
  p_demande_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Session invalide';
  end if;
  update public.demandes_reimpression_etiquette
  set notifie_le = coalesce(notifie_le, now())
  where id = p_demande_id
    and destinataire_id = public.current_employe_id()
    and statut = 'A_IMPRIMER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande de réimpression introuvable';
  end if;
end
$function$;

create or replace function public.terminer_demande_reimpression(
  p_demande_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() is distinct from 'GESTIONNAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au gestionnaire destinataire';
  end if;
  update public.demandes_reimpression_etiquette
  set statut = 'TERMINEE', terminee_le = now()
  where id = p_demande_id
    and destinataire_id = public.current_employe_id()
    and statut = 'A_IMPRIMER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà terminée';
  end if;
end
$function$;

revoke all on function public.demander_reimpression_etiquette(text, uuid)
  from public, anon, authenticated;
revoke all on function public.get_demandes_reimpression_etiquette()
  from public, anon, authenticated;
revoke all on function public.marquer_notification_reimpression(uuid)
  from public, anon, authenticated;
revoke all on function public.terminer_demande_reimpression(uuid)
  from public, anon, authenticated;
grant execute on function public.demander_reimpression_etiquette(text, uuid)
  to authenticated;
grant execute on function public.get_demandes_reimpression_etiquette()
  to authenticated;
grant execute on function public.marquer_notification_reimpression(uuid)
  to authenticated;
grant execute on function public.terminer_demande_reimpression(uuid)
  to authenticated;

create or replace function public.get_approvisionnements()
returns table (
  id uuid,
  produit text,
  code text,
  qte integer,
  prix_achat integer,
  prix_vente integer,
  fournisseur text,
  date text,
  par text,
  synced boolean,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    a.id,
    a.produit,
    a.code,
    a.qte,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat
      else null
    end,
    a.prix_vente,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.fournisseur
      else null
    end,
    a.date,
    a.par,
    a.synced,
    a.created_at
  from public.approvisionnements as a
  where public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
  order by a.created_at desc
$function$;

revoke all on function public.get_approvisionnements()
  from public, anon, authenticated;
grant execute on function public.get_approvisionnements()
  to authenticated;