-- ============================================================================
-- Migration: Corriger le trigger pour utiliser les statuts corrects
-- Date: 2026-12-05
-- Description: 
--  Le trigger utilisait 'Livrée et confirmée' (libellé) au lieu de 'LIVREE' (statut)
--  Cela empêchait la mise à jour des soldes ESPECE lors de la confirmation de livraison
-- ============================================================================

-- Recréer le trigger avec les statuts corrects
CREATE OR REPLACE FUNCTION public.trigger_commande_vente_solde()
RETURNS TRIGGER AS $$
DECLARE
  v_paiement TEXT;
  v_compte_type TEXT;
BEGIN
  -- Vérifier si le statut passe à LIVREE (confirmation de livraison)
  IF NEW.statut = 'LIVREE' AND OLD.statut IS DISTINCT FROM 'LIVREE' THEN
    -- Récupérer le mode de paiement
    v_paiement := NEW.paiement;
    
    -- Mapper le mode de paiement au type de compte
    -- Traiter NULL et les variantes de ESPECE comme ESPECE
    v_compte_type := CASE 
      WHEN v_paiement ILIKE '%MOMO%' OR v_paiement ILIKE '%MOBILE%' THEN 'MOMO'
      WHEN v_paiement ILIKE '%ORANGE%' THEN 'MOMO'
      WHEN v_paiement IS NULL THEN 'ESPECE'
      WHEN v_paiement ILIKE '%ESPECE%' OR v_paiement ILIKE '%CASH%' THEN 'ESPECE'
      ELSE 'ESPECE' -- Default to ESPECE if unknown
    END;
    
    -- Créer un mouvement de trésorerie pour cette commande
    INSERT INTO public.tresorerie_mouvements (
      type, 
      montant, 
      compte_dest_type, 
      description, 
      reference_vente_id, 
      cree_par,
      created_at
    )
    VALUES (
      'VERSEMENT',
      NEW.total,
      v_compte_type,
      'Vente ' || NEW.reference,
      NEW.id,
      auth.uid(),
      now()
    )
    ON CONFLICT DO NOTHING;
    
    -- Mettre à jour le solde du compte
    UPDATE public.tresorerie_comptes
    SET solde = solde + NEW.total, updated_at = now()
    WHERE type = v_compte_type;

    -- Vérifier et créer les stats journalières si elles n'existent pas
    INSERT INTO public.ventes_jour (
      date,
      total,
      nombre_commandes,
      marge_total,
      profit_total,
      created_at
    ) VALUES (
      CURRENT_DATE,
      NEW.total,
      1,
      (NEW.total - COALESCE((
        SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
        FROM commandes_vente_lignes cl
        WHERE cl.commande_vente_id = NEW.id
      ), 0)),
      (NEW.total - COALESCE((
        SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
        FROM commandes_vente_lignes cl
        WHERE cl.commande_vente_id = NEW.id
      ), 0)) -- profit = marge for now
    )
    ON CONFLICT (date) DO UPDATE SET
      total = ventes_jour.total + EXCLUDED.total,
      nombre_commandes = ventes_jour.nombre_commandes + EXCLUDED.nombre_commandes,
      marge_total = ventes_jour.marge_total + EXCLUDED.marge_total,
      profit_total = ventes_jour.profit_total + EXCLUDED.profit_total,
      updated_at = now();
  END IF;
  
  -- Gérer l'annulation de commande (reverser stats et solde)
  IF NEW.statut = 'ANNULEE' AND OLD.statut IS DISTINCT FROM 'ANNULEE' AND OLD.statut = 'LIVREE' THEN
    -- Déterminer le compte
    v_paiement := OLD.paiement;
    v_compte_type := CASE 
      WHEN v_paiement ILIKE '%MOMO%' OR v_paiement ILIKE '%MOBILE%' THEN 'MOMO'
      WHEN v_paiement ILIKE '%ORANGE%' THEN 'MOMO'
      WHEN v_paiement IS NULL THEN 'ESPECE'
      WHEN v_paiement ILIKE '%ESPECE%' OR v_paiement ILIKE '%CASH%' THEN 'ESPECE'
      ELSE 'ESPECE'
    END;
    
    -- Créer un mouvement de retrait
    INSERT INTO public.tresorerie_mouvements (
      type, 
      montant, 
      compte_dest_type, 
      description, 
      reference_vente_id, 
      cree_par,
      created_at
    )
    VALUES (
      'RETRAIT',
      OLD.total,
      v_compte_type,
      'Annulation vente ' || OLD.reference,
      OLD.id,
      auth.uid(),
      now()
    );
    
    -- Reverser le solde
    UPDATE public.tresorerie_comptes
    SET solde = solde - OLD.total, updated_at = now()
    WHERE type = v_compte_type;
    
    -- Reverser les stats journalières
    UPDATE public.ventes_jour SET
      total = total - OLD.total,
      nombre_commandes = nombre_commandes - 1,
      marge_total = marge_total - COALESCE((
        SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
        FROM commandes_vente_lignes cl
        WHERE cl.commande_vente_id = OLD.id
      ), 0),
      profit_total = profit_total - COALESCE((
        SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
        FROM commandes_vente_lignes cl
        WHERE cl.commande_vente_id = OLD.id
      ), 0),
      updated_at = now()
    WHERE date = CURRENT_DATE;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Recréer le trigger
DROP TRIGGER IF EXISTS trg_commande_vente_solde ON public.commandes_vente;
CREATE TRIGGER trg_commande_vente_solde
AFTER UPDATE ON public.commandes_vente
FOR EACH ROW
EXECUTE FUNCTION public.trigger_commande_vente_solde();

-- Backfill: recalculer les soldes pour les commandes LIVREE existantes
UPDATE public.tresorerie_comptes SET solde = 0;

-- Recalculer les soldes pour ESPECE
UPDATE public.tresorerie_comptes tc
SET solde = COALESCE((
  SELECT SUM(cv.total)
  FROM public.commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND (cv.paiement IS NULL OR cv.paiement ILIKE '%ESPECE%' OR cv.paiement ILIKE '%CASH%')
), 0),
updated_at = now()
WHERE tc.type = 'ESPECE';

-- Recalculer les soldes pour MOMO
UPDATE public.tresorerie_comptes tc
SET solde = COALESCE((
  SELECT SUM(cv.total)
  FROM public.commandes_vente cv
  WHERE cv.statut = 'LIVREE'
    AND (cv.paiement ILIKE '%MOMO%' OR cv.paiement ILIKE '%MOBILE%' OR cv.paiement ILIKE '%ORANGE%')
), 0),
updated_at = now()
WHERE tc.type = 'MOMO';

-- Recalculer les stats journalières pour aujourd'hui
DELETE FROM public.ventes_jour WHERE date = CURRENT_DATE;

INSERT INTO public.ventes_jour (date, total, nombre_commandes, marge_total, profit_total, created_at)
SELECT 
  CURRENT_DATE,
  COALESCE(SUM(cv.total), 0),
  COUNT(*),
  COALESCE(SUM(cv.total - COALESCE((
    SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
    FROM commandes_vente_lignes cl
    WHERE cl.commande_vente_id = cv.id
  ), 0)), 0),
  COALESCE(SUM(cv.total - COALESCE((
    SELECT SUM((SELECT prixAchat FROM articles WHERE code = cl.code) * cl.quantite)
    FROM commandes_vente_lignes cl
    WHERE cl.commande_vente_id = cv.id
  ), 0)), 0)
FROM public.commandes_vente cv
WHERE cv.statut = 'LIVREE' AND DATE(cv.created_at) = CURRENT_DATE
ON CONFLICT (date) DO UPDATE SET
  total = EXCLUDED.total,
  nombre_commandes = EXCLUDED.nombre_commandes,
  marge_total = EXCLUDED.marge_total,
  profit_total = EXCLUDED.profit_total,
  updated_at = now();
