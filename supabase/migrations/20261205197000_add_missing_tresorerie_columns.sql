-- ============================================================================
-- Migration: Ajouter les colonnes manquantes à tresorerie_mouvements
-- Date: 2026-12-05
-- Description: Ajouter created_at (déjà présent, donc skip), et remapper les références
-- ============================================================================

-- Les colonnes created_at existe déjà dans tresorerie_mouvements
-- Vérifier si la migration 20261205_add_trigger_soldes.sql a les colonnes correctes

-- Vérifier la structure actuelle et adapter la migration du trigger si nécessaire
-- Le champ 'reference_vente_id' existe (on l'a vu dans la migration précédente)
-- Le champ 'created_at' existe aussi

-- Simplement re-créer la fonction trigger avec les bonnes références de colonnes
CREATE OR REPLACE FUNCTION trigger_commande_vente_solde()
RETURNS TRIGGER AS $$
DECLARE
  v_paiement TEXT;
  v_compte_type TEXT;
BEGIN
  -- Vérifier si le statut passe à "Livrée et confirmée"
  IF NEW.statut = 'Livrée et confirmée' AND OLD.statut IS DISTINCT FROM 'Livrée et confirmée' THEN
    -- Récupérer le mode de paiement
    v_paiement := NEW.paiement;
    
    -- Mapper le mode de paiement au type de compte
    v_compte_type := CASE 
      WHEN v_paiement ILIKE '%MOMO%' OR v_paiement ILIKE '%MOBILE%' THEN 'MOMO'
      WHEN v_paiement ILIKE '%ESPECE%' OR v_paiement ILIKE '%CASH%' THEN 'ESPECE'
      ELSE 'ESPECE' -- Default to ESPECE if unknown
    END;
    
    -- Créer un mouvement de trésorerie pour cette commande
    INSERT INTO tresorerie_mouvements (
      type, 
      montant, 
      compte_dest_type, 
      description, 
      reference_vente_id, 
      cree_par
    )
    VALUES (
      'VERSEMENT',
      NEW.total,
      v_compte_type,
      'Vente ' || NEW.reference,
      NEW.id,
      auth.uid()
    );
    
    -- Mettre à jour le solde du compte
    UPDATE tresorerie_comptes
    SET solde = solde + NEW.total, updated_at = now()
    WHERE type = v_compte_type;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Recréer le trigger
DROP TRIGGER IF EXISTS trg_commande_vente_solde ON commandes_vente;
CREATE TRIGGER trg_commande_vente_solde
AFTER UPDATE ON commandes_vente
FOR EACH ROW
EXECUTE FUNCTION trigger_commande_vente_solde();

-- Backfill: créer des mouvements pour les commandes existantes "Livrée et confirmée"
-- (uniquement si pas déjà créé)
INSERT INTO tresorerie_mouvements (type, montant, compte_dest_type, description, reference_vente_id, cree_par)
SELECT 
  'VERSEMENT',
  cv.total,
  CASE 
    WHEN cv.paiement ILIKE '%MOMO%' OR cv.paiement ILIKE '%MOBILE%' THEN 'MOMO'
    WHEN cv.paiement ILIKE '%ESPECE%' OR cv.paiement ILIKE '%CASH%' THEN 'ESPECE'
    ELSE 'ESPECE'
  END,
  'Vente ' || cv.reference,
  cv.id,
  cv.cree_par
FROM commandes_vente cv
WHERE cv.statut = 'Livrée et confirmée'
  AND NOT EXISTS (
    SELECT 1 FROM tresorerie_mouvements tm
    WHERE tm.reference_vente_id = cv.id
  )
ON CONFLICT DO NOTHING;

-- Recalculer les soldes après le backfill
UPDATE tresorerie_comptes tc
SET solde = COALESCE((
  SELECT SUM(tm.montant)
  FROM tresorerie_mouvements tm
  WHERE tm.type = 'VERSEMENT' AND tm.compte_dest_type = tc.type
), 0)
WHERE tc.type IN ('ESPECE', 'MOMO');
