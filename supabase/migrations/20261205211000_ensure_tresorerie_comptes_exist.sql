-- ============================================================================
-- Migration: S'assurer que les comptes de trésorerie sont initialisés
-- Date: 2026-12-05
-- Description: Vérifie et initialise les comptes ESPECE et MOMO si absent
-- ============================================================================

-- S'assurer que les comptes de trésorerie existent
INSERT INTO tresorerie_comptes (type, solde)
VALUES
  ('ESPECE', 0),
  ('MOMO', 0)
ON CONFLICT (type) DO NOTHING;

-- Recalculer les soldes pour les comptes existants
UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'Livrée et confirmée'
    AND (cv.paiement IS NULL OR cv.paiement = 'ESPECES')
)
WHERE tc.type = 'ESPECE';

UPDATE tresorerie_comptes tc
SET solde = (
  SELECT COALESCE(SUM(cv.total), 0)
  FROM commandes_vente cv
  WHERE cv.statut = 'Livrée et confirmée'
    AND (cv.paiement = 'MOMO' OR cv.paiement = 'ORANGE_MONEY')
)
WHERE tc.type = 'MOMO';
