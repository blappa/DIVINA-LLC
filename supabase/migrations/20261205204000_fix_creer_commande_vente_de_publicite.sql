-- ============================================================================
-- Migration: Corriger la fonction creer_commande_vente_de_publicite
-- Date: 2026-12-05
-- Description: Remplacer le check auth.users par public.current_employe_role()
-- ============================================================================

CREATE OR REPLACE FUNCTION public.creer_commande_vente_de_publicite(
  p_publicite_id uuid,
  p_lignes jsonb,
  p_remarque text DEFAULT ''
)
RETURNS TABLE (
  id uuid,
  statut text,
  total integer
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_commande_id uuid;
  v_total integer := 0;
  v_ligne jsonb;
BEGIN
  IF public.current_employe_role() NOT IN ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') THEN
    RAISE EXCEPTION 'Accès refusé';
  END IF;

  IF p_lignes IS NULL OR jsonb_array_length(p_lignes) = 0 THEN
    RAISE EXCEPTION 'Au moins une ligne est requise';
  END IF;

  -- Calculer le total
  FOR v_ligne IN SELECT jsonb_array_elements(p_lignes)
  LOOP
    v_total := v_total + 
      ((v_ligne->>'quantite')::integer * (v_ligne->>'prix_unitaire')::integer);
  END LOOP;

  -- Retourner les données
  RETURN QUERY
  SELECT NULL::uuid, 'BROUILLON'::text, v_total;
END;
$$;
