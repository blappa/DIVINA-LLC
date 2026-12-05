-- ============================================================================
-- Script de débogage: Vérifier et recalculer les soldes
-- ============================================================================

-- 1. Vérifier les données
SELECT 'Soldes actuels' AS check_point;
SELECT * FROM tresorerie_comptes;

SELECT 'Ventes non annulées' AS check_point;
SELECT COUNT(*) as total_ventes, SUM(total) as montant_total 
FROM commandes_vente 
WHERE statut != 'ANNULEE';

-- 2. Recalculer tous les soldes
SELECT recalculer_tous_soldes() AS recalcul;

-- 3. Vérifier les soldes après recalcul
SELECT 'Soldes après recalcul' AS check_point;
SELECT * FROM tresorerie_comptes;

-- 4. Vérifier les permissions RLS
SELECT 'Test permissions (devrait être propriétaire)' AS check_point;
SELECT role FROM auth.users WHERE id = auth.uid();

-- 5. Essayer d'appeler la fonction directement
SELECT * FROM obtenir_soldes_comptes();
