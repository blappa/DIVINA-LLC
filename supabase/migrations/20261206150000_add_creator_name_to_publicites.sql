-- ============================================================================
-- BUG 2: Add creator name to publicites
-- 
-- Problem: Publicites shows creator ID but not the name
-- Solution: Include creator name in publicites query by joining with employes
-- ============================================================================

-- Update the getPublicites query to include creator's name
-- This requires a migration to the supabase_service.dart file, not SQL
-- The query should be:
-- SELECT 
--   p.id, p.nom, p.created_at, p.derniere_exportation, p.cree_par, 
--   p.assigned_to, p.publicite_articles(article_code, selection_order),
--   CONCAT(e.prenom, ' ', e.nom) as nom_createur
-- FROM publicites p
-- LEFT JOIN employes e ON p.cree_par = e.id
-- ORDER BY p.created_at DESC

-- For now, we'll document that the nom_createur field needs to be computed
-- in the application layer by joining publicites with employes

-- Note: The actual implementation in supabase_service.dart getPublicites() 
-- should be modified to include a computed field or join with employes table
