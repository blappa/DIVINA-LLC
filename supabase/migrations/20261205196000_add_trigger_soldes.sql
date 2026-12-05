-- ============================================================================
-- Migration: Ajouter un trigger pour créer automatiquement les mouvements de trésorerie
-- Quand une commande passe au statut "Livrée et confirmée"
-- ============================================================================

-- Trigger: créer un mouvement de trésorerie quand le statut change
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
      cree_par,
      created_at
    )
    VALUES (
      'VERSEMENT',
      NEW.total,
      v_compte_type,
      'Vente ' || NEW.reference,
      NEW.id,
      auth.uid(),
      now()
    );
    
    -- Mettre à jour le solde du compte
    UPDATE tresorerie_comptes
    SET solde = solde + NEW.total, updated_at = now()
    WHERE type = v_compte_type;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Créer le trigger sur la table commandes_vente
DROP TRIGGER IF EXISTS trg_commande_vente_solde ON commandes_vente;
CREATE TRIGGER trg_commande_vente_solde
AFTER UPDATE ON commandes_vente
FOR EACH ROW
EXECUTE FUNCTION trigger_commande_vente_solde();

-- Backfill: créer des mouvements pour les commandes existantes "Livrée et confirmée"
-- (uniquement si pas déjà créé)
INSERT INTO tresorerie_mouvements (type, montant, compte_dest_type, description, reference_vente_id, cree_par, created_at)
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
  (SELECT id FROM auth.users WHERE role = 'authenticated' LIMIT 1), -- Utilisateur système
  now()
FROM commandes_vente cv
WHERE cv.statut = 'Livrée et confirmée'
  AND NOT EXISTS (
    SELECT 1 FROM tresorerie_mouvements tm
    WHERE tm.reference_vente_id = cv.id
  )
ON CONFLICT DO NOTHING;

-- Recalculer les soldes après le backfill
-- (Les soldes doivent être recalculés depuis zéro basé sur les mouvements)
UPDATE tresorerie_comptes tc
SET solde = COALESCE((
  SELECT SUM(tm.montant)
  FROM tresorerie_mouvements tm
  WHERE tm.type = 'VERSEMENT' AND tm.compte_dest_type = tc.type
), 0)
WHERE tc.type IN ('ESPECE', 'MOMO');


