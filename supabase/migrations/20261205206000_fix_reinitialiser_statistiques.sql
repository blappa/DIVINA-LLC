-- ============================================================================
-- Migration: Corriger la fonction reinitialiser_statistiques
-- Date: 2026-12-05
-- Description: Remplacer le check auth.users par public.current_employe_role()
-- ============================================================================

CREATE OR REPLACE FUNCTION public.reinitialiser_statistiques()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut réinitialiser';
  END IF;

  -- Réinitialiser les soldes des comptes de trésorerie
  UPDATE tresorerie_comptes SET solde = 0, derniere_mise_a_jour = NOW();

  -- Supprimer l'historique des mouvements
  DELETE FROM tresorerie_mouvements;
END;
$$;
