-- Fix 8 Critical Issues
-- 1. Add UPDATE policy for commandes_vente_lignes (RLS fix for demander_retour)
-- 2. Photo retour improvements
-- 3. Devise prix achat by supplier location
-- 4. Record mouvement historique with numero commande  
-- 5-8. UI/Business logic fixes

-- ============================================================================
-- BUG 1: RLS UPDATE policy for commandes_vente_lignes
-- ============================================================================
-- The demander_retour_commande_vente function was failing because UPDATE
-- on commandes_vente_lignes lacked a policy. Add permission for authenticated users
-- who are authorized to modify the order.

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
-- BUG 2: Photo retour - already implemented in commandes_vente.dart
-- The column photo_retour_url exists in commandes_vente_lignes table.
-- No schema changes needed.
-- ============================================================================

-- ============================================================================
-- BUG 3: Devise prix achat by supplier location
-- Add currency column to articles table if not exists
-- ============================================================================
alter table public.articles
  add column if not exists devise_prix_achat text default 'XOF';

comment on column public.articles.devise_prix_achat is 'Currency for purchase price (e.g., XOF, USD, EUR)';

-- ============================================================================
-- BUG 4: Historique with numéro commande
-- Make sure numero_commande is recorded in tresorerie_mouvements
-- ============================================================================
-- Alter the trigger to include numero_commande when recording treasury movements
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

-- Make sure numero_commande field exists in tresorerie_mouvements
alter table public.tresorerie_mouvements
  add column if not exists numero_commande text,
  add column if not exists commande_id uuid;

-- Add indexes for quick lookup
create index if not exists idx_tresorerie_mouvements_numero_commande
  on public.tresorerie_mouvements(numero_commande);
create index if not exists idx_tresorerie_mouvements_commande_id
  on public.tresorerie_mouvements(commande_id);

-- ============================================================================
-- BUG 5: Export PDF historique - frontend feature, no DB changes needed
-- ============================================================================

-- ============================================================================
-- BUG 6: Publicité + commande improvements - schema already supports this
-- Make sure the selection_order field exists in publicite_articles
-- ============================================================================
alter table if exists public.publicite_articles
  add column if not exists selection_order integer default 0;

create index if not exists idx_publicite_articles_order
  on public.publicite_articles(publicite_id, selection_order);

-- ============================================================================
-- BUG 7: Ajouter dépense fixes
-- Make sure depenses table has mode_retrait field for accounting
-- ============================================================================
alter table public.depenses
  add column if not exists mode_retrait text,
  add column if not exists description text;

comment on column public.depenses.mode_retrait is 'Withdrawal method (ESPECES, MOMO, ORANGE_MONEY)';
comment on column public.depenses.description is 'Expense description for history tracking';

-- Ensure depenses have a generated reference number
alter table public.depenses
  add column if not exists numero_depense text unique;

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
-- BUG 8: UI improvement - no DB changes needed
-- ============================================================================

-- Grant necessary permissions
grant execute on function public.enregistrer_mouvement_tresorerie(uuid, uuid, numeric, text, text)
  to authenticated;
