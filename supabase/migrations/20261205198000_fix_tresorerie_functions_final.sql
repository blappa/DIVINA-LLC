-- ============================================================================
-- Migration: Corriger les fonctions trésorerie pour utiliser current_employe_role
-- Date: 2026-12-05
-- Description: Remplacer les vérifications auth.users par public.current_employe_role()
--              et fixer les checks NULL pour les rôles
-- ============================================================================

-- Fonction: obtenir les soldes actuels des comptes (corrigée)
CREATE OR REPLACE FUNCTION public.obtenir_soldes_comptes()
RETURNS TABLE (type text, solde bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut voir les soldes';
  END IF;

  RETURN QUERY
  SELECT tresorerie_comptes.type, tresorerie_comptes.solde
  FROM tresorerie_comptes
  ORDER BY type;
END;
$$;

-- Fonction: obtenir l'historique des mouvements (corrigée)
CREATE OR REPLACE FUNCTION public.obtenir_historique_mouvements(p_limite int DEFAULT 50)
RETURNS TABLE (
  id uuid,
  type text,
  montant bigint,
  compte_source_type text,
  compte_dest_type text,
  description text,
  created_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut voir l''historique';
  END IF;

  RETURN QUERY
  SELECT tresorerie_mouvements.id,
         tresorerie_mouvements.type,
         tresorerie_mouvements.montant,
         tresorerie_mouvements.compte_source_type,
         tresorerie_mouvements.compte_dest_type,
         tresorerie_mouvements.description,
         tresorerie_mouvements.created_at
  FROM tresorerie_mouvements
  ORDER BY created_at DESC
  LIMIT p_limite;
END;
$$;

-- Fonction: enregistrer un mouvement de trésorerie (corrigée)
CREATE OR REPLACE FUNCTION public.enregistrer_mouvement_tresorerie(
  p_type text,
  p_montant bigint,
  p_compte_source_type text,
  p_compte_dest_type text,
  p_description text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_mouvement_id uuid;
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut enregistrer des mouvements';
  END IF;

  IF p_montant <= 0 THEN
    RAISE EXCEPTION 'Le montant doit être positif';
  END IF;

  IF p_type = 'VERSEMENT' AND (p_compte_source_type IS NOT NULL OR p_compte_dest_type IS NULL) THEN
    RAISE EXCEPTION 'VERSEMENT: pas de compte_source, compte_dest_type obligatoire';
  END IF;

  IF p_type = 'RETRAIT' AND (p_compte_source_type IS NULL OR p_compte_dest_type IS NOT NULL) THEN
    RAISE EXCEPTION 'RETRAIT: compte_source_type obligatoire, pas de compte_dest';
  END IF;

  IF p_type = 'TRANSFERT' AND (p_compte_source_type IS NULL OR p_compte_dest_type IS NULL) THEN
    RAISE EXCEPTION 'TRANSFERT: comptes source et destination obligatoires';
  END IF;

  -- Enregistrer le mouvement
  INSERT INTO tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description, cree_par
  ) VALUES (
    p_type, p_montant, p_compte_source_type, p_compte_dest_type, p_description, auth.uid()
  ) RETURNING id INTO v_mouvement_id;

  -- Mettre à jour les soldes
  IF p_type = 'VERSEMENT' THEN
    UPDATE tresorerie_comptes
    SET solde = solde + p_montant, updated_at = now()
    WHERE type = p_compte_dest_type;
  ELSIF p_type = 'RETRAIT' THEN
    UPDATE tresorerie_comptes
    SET solde = solde - p_montant, updated_at = now()
    WHERE type = p_compte_source_type;
  ELSIF p_type = 'TRANSFERT' THEN
    UPDATE tresorerie_comptes
    SET solde = solde - p_montant, updated_at = now()
    WHERE type = p_compte_source_type;
    UPDATE tresorerie_comptes
    SET solde = solde + p_montant, updated_at = now()
    WHERE type = p_compte_dest_type;
  END IF;

  RETURN v_mouvement_id;
END;
$$;

-- Fonction: initialiser les comptes de trésorerie (corrigée)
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
