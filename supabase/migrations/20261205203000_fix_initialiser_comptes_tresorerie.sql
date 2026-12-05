-- ============================================================================
-- Migration: Corriger la fonction initialiser_comptes_tresorerie (151000)
-- Date: 2026-12-05
-- Description: Remplacer le check auth.users par public.current_employe_role()
-- ============================================================================

CREATE OR REPLACE FUNCTION public.initialiser_comptes_tresorerie()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut initialiser';
  END IF;
  INSERT INTO tresorerie_comptes (type, solde) VALUES ('ESPECE', 0), ('MOMO', 0)
  ON CONFLICT (type) DO UPDATE SET solde = EXCLUDED.solde;
END;
$$;
