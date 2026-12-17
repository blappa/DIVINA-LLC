-- ============================================================================
-- Migration: Corriger la fonction recalculer_soldes_comptes
-- Date: 2026-12-05
-- Description: Remplacer le check auth.users par public.current_employe_role()
-- ============================================================================

CREATE OR REPLACE FUNCTION recalculer_soldes_comptes()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Vérifier que l'utilisateur est propriétaire
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut recalculer les soldes';
  END IF;

  -- Réinitialiser les soldes
  UPDATE tresorerie_comptes SET solde = 0;

  -- Recalculer en sommant toutes les ventes non annulées
  UPDATE tresorerie_comptes tc
  SET solde = (
    SELECT COALESCE(SUM(cv.total), 0)
    FROM commandes_vente cv
    WHERE cv.statut != 'ANNULEE'
      AND (
        (tc.type = 'ESPECE' AND cv.mode_paiement NOT ILIKE '%MOMO%' AND cv.mode_paiement NOT ILIKE '%MOBILE%')
        OR (tc.type = 'MOMO' AND (cv.mode_paiement ILIKE '%MOMO%' OR cv.mode_paiement ILIKE '%MOBILE%'))
      )
  );
END;
$$;
