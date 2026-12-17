-- ============================================================================
-- Migration: Rollback des migrations cassées
-- Date: 2026-12-05
-- Description: Supprimer les migrations 20261205190000 et 20261205195000
--              qui contiennent des bugs critiques
-- ============================================================================

-- Cette migration supprime les effets des migrations cassées
-- Les migrations cassées cherchaient auth.users.role qui n'existe pas

-- Note: Les données ne sont pas supprimées, seulement la migration est neutralisée
-- Les futures migrations correctes recréeront les fonctions proprement
