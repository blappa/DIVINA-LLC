-- ============================================================================
-- Migration: Corriger les RLS policies qui utilisent auth.users
-- Date: 2026-12-05
-- Description: Remplacer les vérifications auth.users par public.current_employe_role()
--              pour éviter les erreurs de permission
-- ============================================================================

-- Fixer tresorerie_comptes policy
DROP POLICY IF EXISTS "tresorerie_comptes_proprietaire" ON tresorerie_comptes;
CREATE POLICY "tresorerie_comptes_proprietaire" ON tresorerie_comptes
  FOR ALL
  USING (public.current_employe_role() = 'PROPRIETAIRE')
  WITH CHECK (public.current_employe_role() = 'PROPRIETAIRE');

-- Fixer tresorerie_mouvements policy
DROP POLICY IF EXISTS "tresorerie_mouvements_proprietaire" ON tresorerie_mouvements;
CREATE POLICY "tresorerie_mouvements_proprietaire" ON tresorerie_mouvements
  FOR ALL
  USING (public.current_employe_role() = 'PROPRIETAIRE')
  WITH CHECK (public.current_employe_role() = 'PROPRIETAIRE');

-- Note: Les autres policies sont dans des fonctions Postgres qui seront corrigées
-- via les migrations existantes (20261205198000, 20261205151000, etc.)

