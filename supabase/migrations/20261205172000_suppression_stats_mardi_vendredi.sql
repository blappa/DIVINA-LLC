-- Suppression des données statistiques de mardi et vendredi
-- Mardi: 2026-12-02 (10k)
-- Vendredi: 2026-12-05 (45k)
-- Samedi: 2026-12-06 (25k) - GARDER

-- Vérifier le CA avant suppression
-- Avant: Lun(0) + Mar(10k) + Mer(0) + Jeu(0) + Ven(45k) + Sam(25k) + Dim(0) = 80k
-- Après: Lun(0) + Mer(0) + Jeu(0) + Sam(25k) + Dim(0) = 25k

-- Supprimer les ventes de mardi (2026-12-02)
delete from ventes
where date_trunc('day', created_at at time zone 'Africa/Kinshasa')::date = '2026-12-02'::date;

-- Supprimer les ventes de vendredi (2026-12-05)
delete from ventes
where date_trunc('day', created_at at time zone 'Africa/Kinshasa')::date = '2026-12-05'::date;

-- Recalculer les mouvements de trésorerie associés (qui seraient orphelins)
delete from tresorerie_mouvements
where reference_vente_id not in (select id from commandes_vente);

-- Recalculer les soldes des comptes
update tresorerie_comptes
set solde = coalesce(
  (select sum(montant) from tresorerie_mouvements where tresorerie_mouvements."type" = tresorerie_comptes."type"),
  0
),
derniere_mise_a_jour = now()
where "type" in ('ESPECE', 'MOMO');
