-- ============================================================================
-- MEGA MIGRATION: Fix all 8 critical bugs + create missing tables
-- ============================================================================
-- Combined migration fixing all infrastructure needed for bugs 1-8

-- ============================================================================
-- 1. CREATE missing ventes_jour table (required for treasury tracking)
-- ============================================================================
create table if not exists public.ventes_jour (
  id bigserial primary key,
  date date not null unique,
  total numeric default 0,
  nombre_commandes integer default 0,
  marge_total numeric default 0,
  profit_total numeric default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

alter table public.ventes_jour enable row level security;

drop policy if exists ventes_jour_read on public.ventes_jour;
create policy ventes_jour_read
  on public.ventes_jour for select to authenticated
  using (
    public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  );

create index if not exists idx_ventes_jour_date on public.ventes_jour(date);

-- ============================================================================
-- 2. FIX BUG 1: Add UPDATE policy for commandes_vente_lignes (RLS fix)
-- ============================================================================
-- The demander_retour_commande_vente function was failing because UPDATE
-- on commandes_vente_lignes lacked a policy.

drop policy if exists commandes_vente_lignes_update_authorized
  on public.commandes_vente_lignes;
create policy commandes_vente_lignes_update_authorized
  on public.commandes_vente_lignes for update to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or public.current_employe_role() = 'GESTIONNAIRE'
    or exists (
      select 1
      from public.commandes_vente as c
      where c.id = commandes_vente_lignes.commande_id
        and (
          c.cree_par = public.current_employe_id()
          or c.assigne_a = public.current_employe_id()
          or exists (
            select 1
            from public.commandes_vente_assignees as a
            where a.commande_id = c.id
              and a.employe_id = public.current_employe_id()
          )
        )
    )
  )
  with check (
    public.current_employe_role() = 'PROPRIETAIRE'
    or public.current_employe_role() = 'GESTIONNAIRE'
    or exists (
      select 1
      from public.commandes_vente as c
      where c.id = commandes_vente_lignes.commande_id
        and (
          c.cree_par = public.current_employe_id()
          or c.assigne_a = public.current_employe_id()
          or exists (
            select 1
            from public.commandes_vente_assignees as a
            where a.commande_id = c.id
              and a.employe_id = public.current_employe_id()
          )
        )
    )
  );

-- ============================================================================
-- 3. FIX BUG 3: Add currency field to articles
-- ============================================================================
alter table public.articles
  add column if not exists devise_prix_achat text default 'XOF';

-- ============================================================================
-- 4. FIX BUG 4: Add fields for recording order number in treasury history
-- ============================================================================
alter table public.tresorerie_mouvements
  add column if not exists numero_commande text,
  add column if not exists commande_id uuid;

create index if not exists idx_tresorerie_mouvements_numero_commande
  on public.tresorerie_mouvements(numero_commande);
create index if not exists idx_tresorerie_mouvements_commande_id
  on public.tresorerie_mouvements(commande_id);

-- ============================================================================
-- 5. FIX BUG 6: Add selection order field to publicite_articles
-- ============================================================================
alter table if exists public.publicite_articles
  add column if not exists selection_order integer default 0;

create index if not exists idx_publicite_articles_order
  on public.publicite_articles(publicite_id, selection_order);

-- ============================================================================
-- 6. FIX BUG 7: Add fields for expense tracking and account movements
-- ============================================================================
alter table public.depenses
  add column if not exists mode_retrait text,
  add column if not exists description text,
  add column if not exists numero_depense text unique;

-- Create function to generate expense numbers
create or replace function public.generer_numero_depense()
returns trigger
language plpgsql
as $function$
begin
  if new.numero_depense is null then
    new.numero_depense := 'DEP-' || to_char(now(), 'YYYYMMDD-HHMISS') || '-' || 
      lpad(floor(random() * 10000)::text, 4, '0');
  end if;
  return new;
end
$function$;

drop trigger if exists trigger_generer_numero_depense on public.depenses;
create trigger trigger_generer_numero_depense
  before insert on public.depenses
  for each row
  execute function public.generer_numero_depense();

-- ============================================================================
-- 7. FUNCTION to record treasury movements with order reference
-- ============================================================================
create or replace function public.enregistrer_mouvement_tresorerie(
  p_commande_id uuid,
  p_compte_id uuid,
  p_montant numeric,
  p_type text,
  p_description text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_numero_commande text;
  v_mouvement_id uuid;
begin
  -- Get the order reference number
  select cv.reference into v_numero_commande
  from public.commandes_vente cv
  where cv.id = p_commande_id;

  if v_numero_commande is null then
    raise exception 'Commande non trouvée pour l''enregistrement du mouvement';
  end if;

  -- Insert into tresorerie_mouvements with numero_commande
  insert into public.tresorerie_mouvements (
    compte_id,
    type,
    montant,
    description,
    numero_commande,
    commande_id,
    created_at,
    updated_at
  )
  values (
    p_compte_id,
    p_type,
    p_montant,
    p_description,
    v_numero_commande,
    p_commande_id,
    now(),
    now()
  );
end
$function$;

grant execute on function public.enregistrer_mouvement_tresorerie(uuid, uuid, numeric, text, text)
  to authenticated;
