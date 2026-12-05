-- ============================================================================
-- Migration: Ajouter contraintes manquantes à tresorerie
-- Date: 2026-12-05
-- Description: Ajouter unique constraints et fixer les migrations précédentes
-- ============================================================================

-- Ajouter unique constraint sur tresorerie_comptes.type si elle n'existe pas
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.table_constraints 
    WHERE constraint_name = 'tresorerie_comptes_type_unique'
  ) THEN
    ALTER TABLE tresorerie_comptes
    ADD CONSTRAINT tresorerie_comptes_type_unique UNIQUE (type);
  END IF;
END $$;

-- Ajouter index unique sur reference_vente_id si elle n'existe pas
-- Utiliser un index plutôt qu'une contrainte pour supporter WHERE
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes 
    WHERE tablename = 'tresorerie_mouvements' 
    AND indexname = 'tresorerie_mouvements_reference_vente_id_unique'
  ) THEN
    CREATE UNIQUE INDEX tresorerie_mouvements_reference_vente_id_unique 
    ON tresorerie_mouvements(reference_vente_id) 
    WHERE reference_vente_id IS NOT NULL;
  END IF;
END $$;
