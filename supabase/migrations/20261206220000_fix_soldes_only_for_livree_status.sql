-- Migration 20261206220000: Fix soldes calculation - only count LIVREE status
-- ============================================================================
-- The issue: The trigger maj_soldes_apres_vente was adding to soldes on INSERT,
-- but should only add when status changes to 'LIVREE' (delivered and confirmed).
-- This prevents double-counting and ensures soldes are correct.

-- Drop the old trigger
drop trigger if exists trigger_maj_soldes_vente on commandes_vente;

-- Recreate the function with correct logic
create or replace function maj_soldes_apres_vente()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_compte_type text;
  v_montant integer;
  v_old_compte_type text;
begin
  v_montant := new.total;
  v_compte_type := coalesce(new.paiement, 'ESPECE');
  
  -- Normalize payment types
  if v_compte_type = 'ESPECES' then
    v_compte_type := 'ESPECE';
  end if;
  if v_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
    v_compte_type := 'MOMO';
  end if;

  -- Handle INSERT - do NOT add solde on insert, only when status becomes LIVREE
  if TG_OP = 'INSERT' then
    -- Only add to soldes if the new sale is already LIVREE (rarely happens)
    if new.statut = 'LIVREE' then
      if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
        update tresorerie_comptes
        set solde = solde + v_montant, updated_at = now()
        where type = v_compte_type;
      else
        raise warning 'Compte de trésorerie introuvable pour type: %', v_compte_type;
      end if;
    end if;

  -- Handle UPDATE
  elsif TG_OP = 'UPDATE' then
    v_old_compte_type := coalesce(old.paiement, 'ESPECE');
    if v_old_compte_type = 'ESPECES' then
      v_old_compte_type := 'ESPECE';
    end if;
    if v_old_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
      v_old_compte_type := 'MOMO';
    end if;

    -- Transition from non-LIVREE to LIVREE: add to soldes
    if old.statut != 'LIVREE' and new.statut = 'LIVREE' then
      if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
        update tresorerie_comptes
        set solde = solde + v_montant, updated_at = now()
        where type = v_compte_type;
      end if;

    -- Transition from LIVREE to non-LIVREE (e.g., return): subtract from soldes
    elsif old.statut = 'LIVREE' and new.statut != 'LIVREE' then
      if exists (select 1 from tresorerie_comptes where type = v_old_compte_type) then
        update tresorerie_comptes
        set solde = solde - old.total, updated_at = now()
        where type = v_old_compte_type;
      end if;

    -- Payment method changed while LIVREE: adjust accounts
    elsif old.statut = 'LIVREE' and new.statut = 'LIVREE' and 
          v_old_compte_type is distinct from v_compte_type then
      -- Remove from old account
      if exists (select 1 from tresorerie_comptes where type = v_old_compte_type) then
        update tresorerie_comptes
        set solde = solde - old.total, updated_at = now()
        where type = v_old_compte_type;
      end if;
      -- Add to new account
      if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
        update tresorerie_comptes
        set solde = solde + v_montant, updated_at = now()
        where type = v_compte_type;
      end if;

    -- Amount changed while LIVREE: adjust account
    elsif old.statut = 'LIVREE' and new.statut = 'LIVREE' and old.total is distinct from new.total then
      declare
        v_difference integer := v_montant - old.total;
      begin
        if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
          update tresorerie_comptes
          set solde = solde + v_difference, updated_at = now()
          where type = v_compte_type;
        end if;
      end;
    end if;
  end if;

  return new;
end;
$$;

-- Recreate the trigger
create trigger trigger_maj_soldes_vente
after insert or update on commandes_vente
for each row
execute function maj_soldes_apres_vente();

-- Recalculate soldes based on actual LIVREE status
UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND (cv.paiement IS NULL OR cv.paiement = 'ESPECES' OR cv.paiement = 'ESPECE')
),
updated_at = now()
WHERE tc.type = 'ESPECE';

UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND cv.paiement IN ('MOMO', 'ORANGE_MONEY', 'MOBILE_MONEY')
),
updated_at = now()
WHERE tc.type = 'MOMO';

-- Also exclude any ANNULEE status from soldes
UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND cv.statut != 'ANNULEE'
    AND (cv.paiement IS NULL OR cv.paiement = 'ESPECES' OR cv.paiement = 'ESPECE')
),
updated_at = now()
WHERE tc.type = 'ESPECE';

UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND cv.statut != 'ANNULEE'
    AND cv.paiement IN ('MOMO', 'ORANGE_MONEY', 'MOBILE_MONEY')
),
updated_at = now()
WHERE tc.type = 'MOMO';
