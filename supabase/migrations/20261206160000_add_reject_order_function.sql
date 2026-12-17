-- Function to reject a command awaiting validation
CREATE OR REPLACE FUNCTION rejeter_commande_vente_a_valider(
  p_commande_id UUID,
  p_motif_rejet TEXT
)
RETURNS void AS $$
DECLARE
  v_role TEXT;
  v_statut TEXT;
BEGIN
  -- Verify user is proprietaire
  v_role := auth.jwt()->>'role';
  IF v_role IS NULL OR v_role != 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Only proprietaire can reject orders' USING ERRCODE = '403';
  END IF;

  -- Verify order status is A_VALIDER
  SELECT statut INTO v_statut
  FROM commandes_vente
  WHERE id = p_commande_id;

  IF v_statut IS NULL THEN
    RAISE EXCEPTION 'Order not found' USING ERRCODE = '404';
  END IF;

  IF v_statut != 'A_VALIDER' THEN
    RAISE EXCEPTION 'Order must be in A_VALIDER status to reject' USING ERRCODE = '400';
  END IF;

  -- Update order status to REJETEE and store rejection reason
  UPDATE commandes_vente
  SET statut = 'REJETEE',
      motif_rejet = p_motif_rejet,
      updated_at = NOW()
  WHERE id = p_commande_id;

END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Add motif_rejet column to commandes_vente if it doesn't exist
ALTER TABLE commandes_vente
ADD COLUMN IF NOT EXISTS motif_rejet TEXT DEFAULT NULL;

COMMENT ON COLUMN commandes_vente.motif_rejet IS 'Reason for rejecting an order awaiting validation';
