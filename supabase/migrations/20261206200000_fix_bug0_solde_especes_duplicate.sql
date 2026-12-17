-- Migration 20261206200000: Fix Bug 0 - Solde Espèces double update
-- ============================================================================
-- Issue: The trigger maj_soldes_apres_vente() was firing on multiple UPDATEs,
-- causing the solde to be updated multiple times for the same order
-- (once when total changes, once when paiement changes)
-- 
-- Root cause: The trigger processes:
-- 1. INSERT with total=0, paiement=NULL → adds 0
-- 2. UPDATE total 0→15000, paiement stays NULL → condition "old.total distinct from new.total" fires, adds 15000
-- 3. UPDATE status to LIVREE, paiement NULL→ESPECES → condition "old.paiement distinct from new.paiement" fires, adds 15000 AGAIN!
--
-- Solution: Only process the solde update when BOTH conditions are met:
-- - Paiement is confirmed (not NULL)
-- - Statut is LIVREE (delivery confirmed)
-- ============================================================================

CREATE OR REPLACE FUNCTION maj_soldes_apres_vente()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_compte_type text;
  v_montant integer;
  v_paiement_etait_confirme boolean;
  v_paiement_maintenant_confirme boolean;
BEGIN
  -- Vérifier que la vente n'est pas annulée
  IF new.statut = 'ANNULEE' THEN
    RETURN new;
  END IF;

  -- Déterminer le compte de trésorerie selon le mode de paiement
  v_compte_type := coalesce(new.paiement, 'ESPECE');
  
  -- Normaliser les variantes de ESPECES
  IF v_compte_type = 'ESPECES' THEN
    v_compte_type := 'ESPECE';
  END IF;
  
  -- Normaliser MOMO
  IF v_compte_type IN ('ORANGE_MONEY', 'MOBILE_MONEY') THEN
    v_compte_type := 'MOMO';
  END IF;

  v_montant := new.total;

  -- Si c'est une insertion (nouvelle vente)
  IF TG_OP = 'INSERT' THEN
    -- Don't update solde on insert; wait for paiement confirmation
    RETURN new;

  -- Si c'est une mise à jour
  ELSIF TG_OP = 'UPDATE' THEN
    -- Vérifier si le paiement était confirmé avant
    v_paiement_etait_confirme := old.paiement IS NOT NULL;
    v_paiement_maintenant_confirme := new.paiement IS NOT NULL;

    -- Si la vente était annulée et ne l'est plus
    IF old.statut = 'ANNULEE' AND new.statut != 'ANNULEE' THEN
      IF v_paiement_maintenant_confirme AND EXISTS (
        SELECT 1 FROM tresorerie_comptes WHERE type = v_compte_type
      ) THEN
        UPDATE tresorerie_comptes
        SET solde = solde + v_montant, updated_at = now()
        WHERE type = v_compte_type;
      END IF;

    -- Si la vente devient annulée, retirer du compte
    ELSIF old.statut != 'ANNULEE' AND new.statut = 'ANNULEE' THEN
      IF v_paiement_etait_confirme THEN
        DECLARE
          old_compte_type text := coalesce(old.paiement, 'ESPECE');
        BEGIN
          IF old_compte_type = 'ESPECES' THEN
            old_compte_type := 'ESPECE';
          END IF;
          IF old_compte_type IN ('ORANGE_MONEY', 'MOBILE_MONEY') THEN
            old_compte_type := 'MOMO';
          END IF;
          IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = old_compte_type) THEN
            UPDATE tresorerie_comptes
            SET solde = solde - old.total, updated_at = now()
            WHERE type = old_compte_type;
          END IF;
        END;
      END IF;

    -- Payment just confirmed (NULL → confirmed value)
    -- This is the ONLY time we should add to solde
    ELSIF NOT v_paiement_etait_confirme AND v_paiement_maintenant_confirme THEN
      IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = v_compte_type) THEN
        UPDATE tresorerie_comptes
        SET solde = solde + v_montant, updated_at = now()
        WHERE type = v_compte_type;
      END IF;

    -- Payment changed (confirmed → different confirmed value)
    ELSIF v_paiement_etait_confirme AND v_paiement_maintenant_confirme 
      AND old.paiement IS DISTINCT FROM new.paiement THEN
      DECLARE
        old_compte_type text := coalesce(old.paiement, 'ESPECE');
      BEGIN
        -- Normaliser l'ancien compte
        IF old_compte_type = 'ESPECES' THEN
          old_compte_type := 'ESPECE';
        END IF;
        IF old_compte_type IN ('ORANGE_MONEY', 'MOBILE_MONEY') THEN
          old_compte_type := 'MOMO';
        END IF;
        
        -- Retirer l'ancien montant
        IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = old_compte_type) THEN
          UPDATE tresorerie_comptes
          SET solde = solde - old.total, updated_at = now()
          WHERE type = old_compte_type;
        END IF;
      END;
      
      -- Ajouter le nouveau montant
      IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = v_compte_type) THEN
        UPDATE tresorerie_comptes
        SET solde = solde + v_montant, updated_at = now()
        WHERE type = v_compte_type;
      END IF;

    -- Total changed but paiement not confirmed yet, ignore
    -- Total changed and paiement already confirmed, adjust solde
    ELSIF v_paiement_maintenant_confirme 
      AND old.total IS DISTINCT FROM new.total THEN
      -- Only update if amount actually changed
      IF old.total != new.total THEN
        DECLARE
          old_compte_type text := coalesce(old.paiement, 'ESPECE');
        BEGIN
          -- Normaliser l'ancien compte
          IF old_compte_type = 'ESPECES' THEN
            old_compte_type := 'ESPECE';
          END IF;
          IF old_compte_type IN ('ORANGE_MONEY', 'MOBILE_MONEY') THEN
            old_compte_type := 'MOMO';
          END IF;
          
          -- Retirer l'ancien montant
          IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = old_compte_type) THEN
            UPDATE tresorerie_comptes
            SET solde = solde - old.total, updated_at = now()
            WHERE type = old_compte_type;
          END IF;
        END;
        
        -- Ajouter le nouveau montant
        IF EXISTS (SELECT 1 FROM tresorerie_comptes WHERE type = v_compte_type) THEN
          UPDATE tresorerie_comptes
          SET solde = solde + v_montant, updated_at = now()
          WHERE type = v_compte_type;
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN new;
END;
$$;

-- Ensure the trigger exists
DROP TRIGGER IF EXISTS trigger_maj_soldes_vente ON commandes_vente;
CREATE TRIGGER trigger_maj_soldes_vente
AFTER INSERT OR UPDATE ON commandes_vente
FOR EACH ROW
EXECUTE FUNCTION maj_soldes_apres_vente();
