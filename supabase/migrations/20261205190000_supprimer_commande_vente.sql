-- ============================================================================
-- Migration: Fonction Supprimer Commande de Vente
-- Date: 2026-12-05
-- Description: Permet au propriétaire de supprimer un bon de vente EN_ATTENTE
-- ============================================================================

CREATE OR REPLACE FUNCTION supprimer_commande_vente(p_commande_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_statut text;
	v_role text;
BEGIN
	-- Vérifier que l'utilisateur est propriétaire
	SELECT role INTO v_role FROM auth.users WHERE id = auth.uid();
	IF v_role != 'PROPRIETAIRE' THEN
		RAISE EXCEPTION 'Seul le propriétaire peut supprimer une commande';
	END IF;

	-- Vérifier le statut de la commande (seulement EN_ATTENTE ou début)
	SELECT statut INTO v_statut 
	FROM commandes_vente 
	WHERE id = p_commande_id;
	
	IF v_statut IS NULL THEN
		RAISE EXCEPTION 'Commande introuvable';
	END IF;

	IF v_statut NOT IN ('EN_ATTENTE', 'BROUILLON') THEN
		RAISE EXCEPTION 'La commande ne peut pas être supprimée. Statut actuel: %', v_statut;
	END IF;

	-- Supprimer les lignes de la commande
	DELETE FROM lignes_commande_vente 
	WHERE commande_vente_id = p_commande_id;

	-- Supprimer la commande
	DELETE FROM commandes_vente 
	WHERE id = p_commande_id;
END;
$$;
