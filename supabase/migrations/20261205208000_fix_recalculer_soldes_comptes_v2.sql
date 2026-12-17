-- ============================================================================
-- Migration: Corriger la fonction recalculer_soldes_comptes avec bons noms
-- Date: 2026-12-05
-- Description: Utiliser les bons noms de colonnes pour commandes_vente
--              (paiement au lieu de mode_paiement, cree_le au lieu de created_at)
-- ============================================================================

CREATE OR REPLACE FUNCTION public.recalculer_soldes_comptes()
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

  -- Recalculer en sommant toutes les ventes livrées et confirmées
  -- Espèce: ventes avec paiement = 'ESPECES' ou NULL
  UPDATE tresorerie_comptes tc
  SET solde = (
    SELECT COALESCE(SUM(cv.total), 0)
    FROM commandes_vente cv
    WHERE cv.statut = 'Livrée et confirmée'
      AND (cv.paiement IS NULL OR cv.paiement = 'ESPECES')
  )
  WHERE tc.type = 'ESPECE';

  -- MoMo: ventes avec paiement = 'MOMO' ou 'ORANGE_MONEY'
  UPDATE tresorerie_comptes tc
  SET solde = (
    SELECT COALESCE(SUM(cv.total), 0)
    FROM commandes_vente cv
    WHERE cv.statut = 'Livrée et confirmée'
      AND (cv.paiement = 'MOMO' OR cv.paiement = 'ORANGE_MONEY')
  )
  WHERE tc.type = 'MOMO';
END;
$$;

REVOKE ALL ON FUNCTION public.recalculer_soldes_comptes()
  FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.recalculer_soldes_comptes()
  TO authenticated;
