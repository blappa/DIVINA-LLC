-- Vérification de l'état après reset CA

-- 1. Vérifier qu'il n'y a pas de ventes
SELECT COUNT(*) as nombre_ventes FROM commandes_vente;

-- 2. Vérifier les soldes de trésorerie
SELECT type, solde FROM tresorerie_comptes ORDER BY type;

-- 3. Vérifier qu'il n'y a pas de mouvements
SELECT COUNT(*) as nombre_mouvements FROM tresorerie_mouvements;

-- 4. Calculer le CA par mois (devrait être vide)
SELECT 
  date_trunc('month', cree_le at time zone 'Africa/Kinshasa')::date as mois,
  COALESCE(SUM(total), 0) as ca
FROM commandes_vente
WHERE statut != 'ANNULEE'
GROUP BY date_trunc('month', cree_le at time zone 'Africa/Kinshasa')
ORDER BY mois DESC;
