-- ============================================================================
-- Migration: Rendre la description obligatoire dans tresorerie_mouvements
-- Date: 2026-12-05
-- Description: 
--  La colonne 'description' doit être NOT NULL (obligatoire)
--  Cela garantit que tous les mouvements de trésorerie ont une justification
-- ============================================================================

-- Mettre à jour les lignes existantes avec description NULL
UPDATE public.tresorerie_mouvements
SET description = 'Mouvement historique sans description'
WHERE description IS NULL;

-- Modifier la colonne pour ajouter la contrainte NOT NULL
ALTER TABLE public.tresorerie_mouvements
ALTER COLUMN description SET NOT NULL;

-- Vérifier que la migration est appliquée
SELECT COUNT(*) as total_mouvements, COUNT(description) as avec_description FROM public.tresorerie_mouvements;
