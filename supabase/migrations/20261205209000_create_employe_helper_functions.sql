-- ============================================================================
-- Migration: Créer les fonctions current_employe_role et current_employe_id
-- Date: 2026-12-05
-- Description: Crée les fonctions helpers pour obtenir le rôle et l'ID
--              de l'employé actuellement connecté
-- ============================================================================

-- Fonction: obtenir l'ID de l'employé actuel
CREATE OR REPLACE FUNCTION public.current_employe_id()
RETURNS uuid
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT e.id
  FROM employes e
  WHERE e.auth_user_id = auth.uid()
  LIMIT 1;
$$;

-- Fonction: obtenir le rôle de l'employé actuel
CREATE OR REPLACE FUNCTION public.current_employe_role()
RETURNS text
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT e.role
  FROM employes e
  WHERE e.auth_user_id = auth.uid()
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.current_employe_id()
  FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.current_employe_id()
  TO authenticated;

REVOKE ALL ON FUNCTION public.current_employe_role()
  FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.current_employe_role()
  TO authenticated;
