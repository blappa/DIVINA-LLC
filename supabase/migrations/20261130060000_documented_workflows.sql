alter table public.articles
  add column if not exists image_url text,
  add column if not exists actif boolean not null default true;

alter table public.fournisseurs
  add column if not exists contact text,
  add column if not exists ville text,
  add column if not exists adresse text,
  add column if not exists produits text[] not null default '{}',
  add column if not exists delai_livraison text,
  add column if not exists notes text,
  add column if not exists actif boolean not null default true,
  add column if not exists archived_at timestamptz;

alter table public.depenses
  add column if not exists categorie text not null default 'Autre',
  add column if not exists date_depense date not null default current_date,
  add column if not exists mode_paiement text not null default 'ESPECES',
  add column if not exists description text;

alter table public.ventes
  add column if not exists mode_paiement text not null default 'ESPECES',
  add column if not exists client_telephone text,
  add column if not exists remise integer not null default 0,
  add column if not exists motif_remise text,
  add column if not exists operation_id uuid;

create table if not exists public.mouvements_stock (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles (id) on delete restrict,
  employe_id uuid references public.employes (id) on delete set null,
  type text not null check (
    type in ('VENTE', 'RECEPTION', 'AJUSTEMENT', 'ANNULATION')
  ),
  variation integer not null check (variation <> 0),
  reference_type text,
  reference_id uuid,
  operation_id uuid,
  motif text,
  created_at timestamptz not null default now()
);

create table if not exists public.commandes_fournisseurs (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  fournisseur_id uuid not null references public.fournisseurs (id) on delete restrict,
  cree_par uuid references public.employes (id) on delete set null,
  statut text not null default 'EN_ATTENTE' check (
    statut in ('EN_ATTENTE', 'PARTIELLE', 'RECUE', 'ANNULEE')
  ),
  date_commande date not null default current_date,
  date_prevue date,
  notes text,
  total integer not null default 0 check (total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.commandes_fournisseurs_lignes (
  id uuid primary key default gen_random_uuid(),
  commande_id uuid not null references public.commandes_fournisseurs (id) on delete cascade,
  article_id uuid not null references public.articles (id) on delete restrict,
  code text not null,
  produit text not null,
  qte_commandee integer not null check (qte_commandee > 0),
  qte_recue integer not null default 0 check (
    qte_recue >= 0 and qte_recue <= qte_commandee
  ),
  prix_achat integer not null check (prix_achat >= 0),
  unique (commande_id, article_id)
);

create table if not exists public.commandes_vente (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  cree_par uuid not null references public.employes (id) on delete restrict,
  client text not null,
  client_telephone text,
  adresse_livraison text not null,
  statut text not null default 'EN_ATTENTE' check (
    statut in ('EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE', 'ANNULEE')
  ),
  assigne_a uuid references public.employes (id) on delete set null,
  paiement text check (
    paiement is null or paiement in ('ESPECES', 'MOMO', 'ORANGE_MONEY')
  ),
  total integer not null default 0 check (total >= 0),
  cree_le timestamptz not null default now(),
  prise_en_charge_le timestamptz,
  livree_le timestamptz,
  updated_at timestamptz not null default now()
);

create table if not exists public.commandes_vente_lignes (
  id uuid primary key default gen_random_uuid(),
  commande_id uuid not null references public.commandes_vente (id) on delete cascade,
  article_id uuid not null references public.articles (id) on delete restrict,
  code text not null,
  produit text not null,
  quantite integer not null check (quantite > 0),
  prix_unitaire integer not null check (prix_unitaire >= 0),
  total integer not null check (total >= 0)
);

create table if not exists public.commandes_vente_assignees (
  commande_id uuid not null references public.commandes_vente (id) on delete cascade,
  employe_id uuid not null references public.employes (id) on delete restrict,
  primary key (commande_id, employe_id)
);

create table if not exists public.historique_reimpressions (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles (id) on delete restrict,
  employe_id uuid references public.employes (id) on delete set null,
  quantite integer not null check (quantite > 0),
  motif text not null check (motif in ('PERDUE', 'DEGRADEE')),
  created_at timestamptz not null default now()
);

create table if not exists public.objectifs_ca (
  id uuid primary key default gen_random_uuid(),
  cree_par uuid not null references public.employes (id) on delete restrict,
  montant_cible integer not null check (montant_cible > 0),
  debut date not null,
  fin date not null,
  frequence_notification text not null default 'HEBDOMADAIRE'
    check (frequence_notification in ('QUOTIDIENNE', 'HEBDOMADAIRE')),
  suivre boolean not null default true,
  statut text not null default 'ACTIF'
    check (statut in ('ACTIF', 'TERMINE', 'ANNULE')),
  created_at timestamptz not null default now(),
  check (fin >= debut)
);

create table if not exists public.notifications_objectif (
  id uuid primary key default gen_random_uuid(),
  objectif_id uuid not null references public.objectifs_ca (id) on delete cascade,
  type text not null check (
    type in ('RETARD', 'BON_RYTHME', '90_POURCENT', 'ATTEINT', 'BILAN')
  ),
  message text not null,
  envoyee_le timestamptz not null default now(),
  lue_le timestamptz
);

create table if not exists public.promotions (
  id uuid primary key default gen_random_uuid(),
  article_id uuid references public.articles (id) on delete cascade,
  titre text not null,
  description text,
  remise_pourcentage numeric(5, 2) not null
    check (remise_pourcentage > 0 and remise_pourcentage <= 100),
  debut timestamptz,
  fin timestamptz,
  actif boolean not null default false,
  cree_par uuid references public.employes (id) on delete set null,
  created_at timestamptz not null default now(),
  check (fin is null or debut is null or fin > debut)
);

create table if not exists public.operations_synchronisation (
  operation_id uuid primary key,
  employe_id uuid references public.employes (id) on delete set null,
  appareil_id text not null,
  type text not null,
  resultat jsonb,
  created_at timestamptz not null default now()
);

create unique index if not exists mouvements_stock_operation_article_key
  on public.mouvements_stock (operation_id, article_id)
  where operation_id is not null;
create index if not exists mouvements_stock_article_created_idx
  on public.mouvements_stock (article_id, created_at desc);
create index if not exists commandes_fournisseurs_fournisseur_date_idx
  on public.commandes_fournisseurs (fournisseur_id, created_at desc);
create index if not exists commandes_fournisseurs_statut_idx
  on public.commandes_fournisseurs (statut, created_at desc);
create index if not exists commandes_fournisseurs_lignes_commande_idx
  on public.commandes_fournisseurs_lignes (commande_id);
create index if not exists commandes_vente_statut_date_idx
  on public.commandes_vente (statut, cree_le desc);
create index if not exists commandes_vente_assignees_employe_idx
  on public.commandes_vente_assignees (employe_id, commande_id);
create index if not exists commandes_vente_lignes_commande_idx
  on public.commandes_vente_lignes (commande_id);
create index if not exists ventes_created_at_idx
  on public.ventes (created_at desc);

alter table public.mouvements_stock enable row level security;
alter table public.commandes_fournisseurs enable row level security;
alter table public.commandes_fournisseurs_lignes enable row level security;
alter table public.commandes_vente enable row level security;
alter table public.commandes_vente_lignes enable row level security;
alter table public.commandes_vente_assignees enable row level security;
alter table public.historique_reimpressions enable row level security;
alter table public.objectifs_ca enable row level security;
alter table public.notifications_objectif enable row level security;
alter table public.promotions enable row level security;
alter table public.operations_synchronisation enable row level security;

revoke all on public.mouvements_stock, public.commandes_fournisseurs,
  public.commandes_fournisseurs_lignes, public.commandes_vente,
  public.commandes_vente_lignes, public.commandes_vente_assignees,
  public.historique_reimpressions, public.objectifs_ca,
  public.notifications_objectif, public.promotions,
  public.operations_synchronisation
  from public, anon, authenticated;

grant usage on schema public to authenticated;
grant select on public.commandes_fournisseurs, public.commandes_vente,
  public.commandes_vente_lignes, public.commandes_vente_assignees,
  public.historique_reimpressions, public.objectifs_ca,
  public.notifications_objectif, public.promotions
  to authenticated;
grant select (
  id, commande_id, article_id, code, produit, qte_commandee, qte_recue
) on public.commandes_fournisseurs_lignes to authenticated;
grant insert, update on public.fournisseurs to authenticated;
grant select on public.fournisseurs to authenticated;
grant select, insert on public.depenses to authenticated;
grant select on public.mouvements_stock to authenticated;
revoke all on public.articles from public, anon, authenticated;
grant select (id, code, nom, prix_vente, quantite, categorie, actif, image_url)
  on public.articles to authenticated;
revoke all on public.approvisionnements from public, anon, authenticated;

drop policy if exists articles_read_active on public.articles;
create policy articles_read_active
  on public.articles for select to authenticated
  using (actif is true and public.current_employe_role() is not null);
drop policy if exists articles_manage_owner_or_manager on public.articles;
create policy articles_manage_owner_or_manager
  on public.articles for all to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'))
  with check (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));

drop policy if exists fournisseurs_read_active on public.fournisseurs;
create policy fournisseurs_read_active
  on public.fournisseurs for select to authenticated
  using (
    actif is true
    and public.current_employe_role() in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'
    )
  );
drop policy if exists fournisseurs_manage_owner on public.fournisseurs;
create policy fournisseurs_manage_owner
  on public.fournisseurs for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

drop policy if exists depenses_read_manager_or_owner on public.depenses;
create policy depenses_read_manager_or_owner
  on public.depenses for select to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));
drop policy if exists depenses_insert_manager_or_owner on public.depenses;
create policy depenses_insert_manager_or_owner
  on public.depenses for insert to authenticated
  with check (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));

drop policy if exists mouvements_stock_read_manager_or_owner
  on public.mouvements_stock;
create policy mouvements_stock_read_manager_or_owner
  on public.mouvements_stock for select to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));

drop policy if exists commandes_fournisseurs_read_manager_or_owner
  on public.commandes_fournisseurs;
create policy commandes_fournisseurs_read_manager_or_owner
  on public.commandes_fournisseurs for select to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));
drop policy if exists commandes_fournisseurs_insert_owner
  on public.commandes_fournisseurs;
create policy commandes_fournisseurs_insert_owner
  on public.commandes_fournisseurs for insert to authenticated
  with check (public.current_employe_role() = 'PROPRIETAIRE');
drop policy if exists commandes_fournisseurs_update_manager_or_owner
  on public.commandes_fournisseurs;
create policy commandes_fournisseurs_update_manager_or_owner
  on public.commandes_fournisseurs for update to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'))
  with check (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));

drop policy if exists commandes_fournisseurs_lignes_read_manager_or_owner
  on public.commandes_fournisseurs_lignes;
create policy commandes_fournisseurs_lignes_read_manager_or_owner
  on public.commandes_fournisseurs_lignes for select to authenticated
  using (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE'));
drop policy if exists commandes_fournisseurs_lignes_write_owner
  on public.commandes_fournisseurs_lignes;
create policy commandes_fournisseurs_lignes_write_owner
  on public.commandes_fournisseurs_lignes for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

drop policy if exists commandes_vente_read_owner_or_assigned
  on public.commandes_vente;
create policy commandes_vente_read_owner_or_assigned
  on public.commandes_vente for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or assigne_a = public.current_employe_id()
    or exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = commandes_vente.id
        and a.employe_id = public.current_employe_id()
    )
  );
drop policy if exists commandes_vente_insert_owner on public.commandes_vente;
create policy commandes_vente_insert_owner
  on public.commandes_vente for insert to authenticated
  with check (
    public.current_employe_role() = 'PROPRIETAIRE'
    and cree_par = public.current_employe_id()
  );
drop policy if exists commandes_vente_lignes_read_owner_or_assigned
  on public.commandes_vente_lignes;
create policy commandes_vente_lignes_read_owner_or_assigned
  on public.commandes_vente_lignes for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or exists (
      select 1
      from public.commandes_vente as c
      where c.id = commandes_vente_lignes.commande_id
        and (
          c.assigne_a = public.current_employe_id()
          or exists (
            select 1
            from public.commandes_vente_assignees as a
            where a.commande_id = c.id
              and a.employe_id = public.current_employe_id()
          )
        )
    )
  );
drop policy if exists commandes_vente_assignees_read_owner_or_self
  on public.commandes_vente_assignees;
create policy commandes_vente_assignees_read_owner_or_self
  on public.commandes_vente_assignees for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or employe_id = public.current_employe_id()
  );

drop policy if exists historique_reimpressions_read_authenticated
  on public.historique_reimpressions;
create policy historique_reimpressions_read_authenticated
  on public.historique_reimpressions for select to authenticated
  using (public.current_employe_role() is not null);
drop policy if exists objectifs_ca_manage_owner on public.objectifs_ca;
create policy objectifs_ca_manage_owner
  on public.objectifs_ca for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');
drop policy if exists notifications_objectif_read_owner
  on public.notifications_objectif;
create policy notifications_objectif_read_owner
  on public.notifications_objectif for select to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');
drop policy if exists promotions_manage_owner on public.promotions;
create policy promotions_manage_owner
  on public.promotions for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

drop function if exists public.get_articles();

create or replace function public.get_articles()
returns table (
  code text,
  nom text,
  prix_vente integer,
  quantite integer,
  categorie text,
  prix_achat integer
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    a.code,
    a.nom,
    a.prix_vente,
    a.quantite,
    a.categorie,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat
      else null
    end
  from public.articles as a
  where public.current_employe_role() is not null
    and a.actif is true
  order by a.code
$function$;

create or replace function public.ajuster_stock(
  p_code text,
  p_nouveau_stock integer,
  p_motif text default 'Ajustement de stock'
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_article public.articles%rowtype;
  v_variation integer;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_nouveau_stock is null or p_nouveau_stock < 0 then
    raise exception using errcode = '22023', message = 'Stock invalide';
  end if;

  select a.* into v_article
  from public.articles as a
  where a.code = p_code and a.actif is true
  for update;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_role = 'GESTIONNAIRE' and p_nouveau_stock < v_article.quantite then
    raise exception using errcode = '42501', message = 'Réduction de stock non autorisée';
  end if;

  v_variation := p_nouveau_stock - v_article.quantite;
  if v_variation <> 0 then
    update public.articles
    set quantite = p_nouveau_stock, updated_at = now()
    where id = v_article.id;
    insert into public.mouvements_stock (
      article_id, employe_id, type, variation, motif
    ) values (
      v_article.id, v_employe_id, 'AJUSTEMENT', v_variation,
      coalesce(nullif(btrim(p_motif), ''), 'Ajustement de stock')
    );
  end if;
  return p_nouveau_stock;
end
$function$;

create or replace function public.enregistrer_approvisionnement(
  p_code text,
  p_quantite integer,
  p_fournisseur text,
  p_date text,
  p_prix_achat integer default null,
  p_prix_vente integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_employe public.employes%rowtype;
  v_article public.articles%rowtype;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_quantite is null or p_quantite <= 0 then
    raise exception using errcode = '22023', message = 'La quantité doit être positive';
  end if;
  if v_role <> 'PROPRIETAIRE'
    and (p_prix_achat is not null or p_prix_vente is not null) then
    raise exception using errcode = '42501', message = 'Modification de prix non autorisée';
  end if;
  if p_prix_achat is not null and p_prix_achat < 0
    or p_prix_vente is not null and p_prix_vente < 0 then
    raise exception using errcode = '22023', message = 'Prix invalide';
  end if;

  select e.* into v_employe
  from public.employes as e
  where e.id = v_employe_id and e.actif is true;
  select a.* into v_article
  from public.articles as a
  where a.code = p_code and a.actif is true
  for update;
  if v_employe.id is null or v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Employé ou article introuvable';
  end if;

  update public.articles
  set quantite = quantite + p_quantite,
      prix_achat = coalesce(p_prix_achat, prix_achat),
      prix_vente = coalesce(p_prix_vente, prix_vente),
      updated_at = now()
  where id = v_article.id
  returning * into v_article;

  insert into public.approvisionnements (
    produit, code, qte, prix_achat, prix_vente, fournisseur, date, par, synced
  ) values (
    v_article.nom, v_article.code, p_quantite, v_article.prix_achat,
    v_article.prix_vente, coalesce(nullif(btrim(p_fournisseur), ''), 'Inconnu'),
    p_date, v_employe.prenom, true
  );
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, motif
  ) values (
    v_article.id, v_employe.id, 'RECEPTION', p_quantite,
    'APPROVISIONNEMENT', 'Réception de stock'
  );

  return jsonb_build_object(
    'code', v_article.code,
    'quantite', v_article.quantite,
    'prix_vente', v_article.prix_vente,
    'prix_achat', case
      when v_role = 'PROPRIETAIRE' then v_article.prix_achat
      else null
    end
  );
end
$function$;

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
    a.id, a.produit, a.code, a.qte,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat
      else null
    end,
    a.prix_vente, a.fournisseur, a.date, a.par, a.synced, a.created_at
  from public.approvisionnements as a
  where public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
  order by a.created_at desc
$function$;

revoke all on function public.get_articles() from public, anon;
revoke all on function public.ajuster_stock(text, integer, text) from public, anon;
revoke all on function public.enregistrer_approvisionnement(
  text, integer, text, text, integer, integer
) from public, anon;
revoke all on function public.get_approvisionnements() from public, anon;
grant execute on function public.get_articles() to authenticated;
grant execute on function public.ajuster_stock(text, integer, text) to authenticated;
grant execute on function public.enregistrer_approvisionnement(
  text, integer, text, text, integer, integer
) to authenticated;
grant execute on function public.get_approvisionnements() to authenticated;

create or replace function public.get_lignes_commande_fournisseur(
  p_commande_id uuid
)
returns table (
  id uuid,
  commande_id uuid,
  article_id uuid,
  code text,
  produit text,
  qte_commandee integer,
  qte_recue integer,
  prix_achat integer
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    l.id,
    l.commande_id,
    l.article_id,
    l.code,
    l.produit,
    l.qte_commandee,
    l.qte_recue,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then l.prix_achat
      else null
    end
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id
    and public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
  order by l.produit
$function$;
revoke all on function public.get_lignes_commande_fournisseur(uuid)
  from public, anon;
grant execute on function public.get_lignes_commande_fournisseur(uuid)
  to authenticated;
