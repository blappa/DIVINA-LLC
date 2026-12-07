# Plan de test - Mode de paiement

## Tests à effectuer

### Test 1: Création de brouillon avec mode de paiement
1. Ouvrir la page de création de commande
2. Remplir: nom du client, téléphone, adresse
3. Vérifier que le champ "Mode de paiement" est présent et obligatoire
4. Essayer de soumettre SANS sélectionner le mode → devrait afficher une erreur
5. Sélectionner un mode de paiement (ex: Espèces)
6. Enregistrer en brouillon
7. Recharger le brouillon → le mode de paiement devrait être restauré

### Test 2: Pré-remplissage du client depuis publicité
1. Depuis la page de publicités, cliquer sur "CRÉER UNE COMMANDE"
2. Vérifier que le champ "Nom du client" est pré-rempli avec le nom du client de la publicité
3. Le champ "Mode de paiement" doit être visible et vide

### Test 3: Soumission de commande avec mode de paiement
1. Créer une commande avec mode de paiement = "Mobile Money"
2. Ajouter des articles
3. Soumettre la commande
4. Vérifier que la commande est créée avec le mode de paiement sauvegardé dans le brouillon

### Test 4: Confirmation de livraison
1. Accéder à une commande à l'état "EN_LIVRAISON"
2. Vérifier que le champ "Mode de paiement" est toujours disponible avant confirmation
3. Confirmer la livraison avec un mode de paiement
4. Vérifier que le paiement est enregistré correctement

## Critères de succès

- ✓ Le champ "Mode de paiement" est présent sur la page de création de commande
- ✓ Le champ est obligatoire
- ✓ La valeur est sauvegardée dans le brouillon
- ✓ La valeur est restaurée depuis le brouillon
- ✓ Le "Nom du client" est pré-rempli depuis la publicité
- ✓ Pas d'erreur de compilation
- ✓ Pas de régression sur les autres fonctionnalités
