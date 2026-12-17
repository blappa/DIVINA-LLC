-- Allow proprietaire to modify lines in A_VALIDER orders before validation
CREATE OR REPLACE FUNCTION modifier_lignes_commande_a_valider(
  p_commande_id UUID,
  p_lignes JSONB
)
RETURNS void AS $$
DECLARE
  v_role TEXT;
  v_statut TEXT;
  v_ligne JSONB;
  v_ligne_id UUID;
  v_code TEXT;
  v_produit TEXT;
  v_quantite INTEGER;
  v_prix_unitaire INTEGER;
  v_prix_achat INTEGER;
  v_devise_achat TEXT;
  v_fournisseur TEXT;
  v_image_url TEXT;
  v_existing_id UUID;
BEGIN
  -- Verify user is proprietaire
  v_role := auth.jwt()->>'role';
  IF v_role IS NULL OR v_role != 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Only proprietaire can modify orders' USING ERRCODE = '403';
  END IF;

  -- Verify order status is A_VALIDER
  SELECT statut INTO v_statut
  FROM commandes_vente
  WHERE id = p_commande_id;

  IF v_statut IS NULL THEN
    RAISE EXCEPTION 'Order not found' USING ERRCODE = '404';
  END IF;

  IF v_statut != 'A_VALIDER' THEN
    RAISE EXCEPTION 'Order must be in A_VALIDER status to modify lines' USING ERRCODE = '400';
  END IF;

  -- Process each line
  FOR v_ligne IN SELECT * FROM jsonb_array_elements(p_lignes)
  LOOP
    v_ligne_id := (v_ligne->>'id')::UUID;
    v_code := v_ligne->>'code';
    v_produit := v_ligne->>'produit';
    v_quantite := (v_ligne->>'quantite')::INTEGER;
    v_prix_unitaire := (v_ligne->>'prix_unitaire')::INTEGER;
    v_prix_achat := (v_ligne->>'prix_achat')::INTEGER;
    v_devise_achat := v_ligne->>'devise_achat';
    v_fournisseur := v_ligne->>'fournisseur';
    v_image_url := v_ligne->>'image_produit_url';

    -- Check if line ID looks like a database UUID (existing) or timestamp (new)
    -- Existing lines will have valid UUIDs, new ones will have timestamps as strings
    IF v_ligne_id IS NOT NULL THEN
      -- Try to update existing line
      UPDATE commandes_vente_lignes
      SET prix_unitaire = v_prix_unitaire,
          total = (v_prix_unitaire::BIGINT * quantite)::INTEGER,
          updated_at = NOW()
      WHERE id = v_ligne_id AND commande_id = p_commande_id;

      -- If no rows updated, it's a new line
      IF NOT FOUND THEN
        INSERT INTO commandes_vente_lignes (
          id, commande_id, code, produit, quantite, 
          prix_unitaire, total, prix_achat, devise_achat, 
          fournisseur, image_produit_url, created_at, updated_at
        ) VALUES (
          v_ligne_id, p_commande_id, v_code, v_produit, v_quantite,
          v_prix_unitaire, (v_prix_unitaire::BIGINT * v_quantite)::INTEGER,
          v_prix_achat, v_devise_achat, v_fournisseur, v_image_url,
          NOW(), NOW()
        );
      END IF;
    ELSE
      -- Insert new line with generated UUID
      INSERT INTO commandes_vente_lignes (
        commande_id, code, produit, quantite,
        prix_unitaire, total, prix_achat, devise_achat,
        fournisseur, image_produit_url, created_at, updated_at
      ) VALUES (
        p_commande_id, v_code, v_produit, v_quantite,
        v_prix_unitaire, (v_prix_unitaire::BIGINT * v_quantite)::INTEGER,
        v_prix_achat, v_devise_achat, v_fournisseur, v_image_url,
        NOW(), NOW()
      );
    END IF;
  END LOOP;

  -- Delete lines not in the new list
  DELETE FROM commandes_vente_lignes
  WHERE commande_id = p_commande_id
  AND id NOT IN (
    SELECT (value->>'id')::UUID
    FROM jsonb_array_elements(p_lignes)
    WHERE (value->>'id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  );

END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
