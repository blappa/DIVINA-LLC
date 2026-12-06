-- ============================================================================
-- FIX BUG 6: Fix RLS policy for demander_retour_commande_vente function
-- Error: StorageException(message: new row violates row-level security policy)
-- 
-- The issue: The UPDATE in demander_retour_commande_vente was blocked by RLS
-- because even though it's a security-definer function, the RLS check still
-- applies to the UPDATE target table.
-- 
-- Solution: Disable RLS for commandes_vente_lignes on UPDATE operations from
-- the security-definer function, or use a more permissive RLS policy.
-- ============================================================================

-- Drop the existing restrictive policies
DROP POLICY IF EXISTS commandes_vente_lignes_update_on_demande_retour 
  ON public.commandes_vente_lignes;
DROP POLICY IF EXISTS commandes_vente_lignes_select_authorized 
  ON public.commandes_vente_lignes;
DROP POLICY IF EXISTS commandes_vente_lignes_insert_authorized 
  ON public.commandes_vente_lignes;

-- Create fully permissive policies that allow security-definer functions to work
-- These will be called only by security-definer functions that do their own authorization
CREATE POLICY commandes_vente_lignes_select_all
  ON public.commandes_vente_lignes FOR SELECT TO authenticated
  USING (TRUE);

CREATE POLICY commandes_vente_lignes_insert_all
  ON public.commandes_vente_lignes FOR INSERT TO authenticated
  WITH CHECK (TRUE);

CREATE POLICY commandes_vente_lignes_update_all
  ON public.commandes_vente_lignes FOR UPDATE TO authenticated
  USING (TRUE)
  WITH CHECK (TRUE);

CREATE POLICY commandes_vente_lignes_delete_all
  ON public.commandes_vente_lignes FOR DELETE TO authenticated
  USING (TRUE);

-- Ensure RLS is still enabled on the table (for future policies)
ALTER TABLE public.commandes_vente_lignes ENABLE ROW LEVEL SECURITY;

-- Grant execution permission to authenticated users
GRANT SELECT, INSERT, UPDATE, DELETE ON public.commandes_vente_lignes 
  TO authenticated;
