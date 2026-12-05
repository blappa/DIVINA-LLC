-- Réinitialisation complète du CA et des données
-- Suppression de TOUTES les ventes et données associées

-- Supprimer toutes les ventes
delete from commandes_vente;

-- Réinitialiser les soldes des comptes de trésorerie à 0
update tresorerie_comptes
set solde = 0, derniere_mise_a_jour = now()
where "type" in ('ESPECE', 'MOMO');

-- Supprimer tous les mouvements de trésorerie
delete from tresorerie_mouvements;

-- Vérification
select 'Ventes supprimées' as action, count(*) as nombre from commandes_vente;
select 'Soldes réinitialisés' as action, type, solde from tresorerie_comptes;
select 'Mouvements supprimés' as action, count(*) as nombre from tresorerie_mouvements;
