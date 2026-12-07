# GUIDE DE TEST DÉTAILLÉ - Ajout du "Mode de paiement"

## Résumé des changements
Le champ "Mode de paiement" a été ajouté sur la page de création de commande (brouillon) pour permettre à l'utilisateur de sélectionner un mode de paiement dès la création, avant la livraison.

## Code modifié
Fichier: `lib/commandes_vente.dart`

### 1. Déclaration de la variable (ligne 86)
```dart
String? _modePaiementBrouillon;  // Stocke le mode de paiement sélectionné
```

### 2. Formulaire de création (lignes 1109-1136)
Un dropdown a été ajouté après le champ "Adresse de livraison" avec 3 options:
- Espèces
- Mobile Money  
- Orange Money

Le champ est **obligatoire** et **désactivé pendant l'enregistrement**.

### 3. Sauvegarde du brouillon (ligne 725)
Le mode de paiement est sauvegardé dans les données du brouillon:
```dart
'mode_paiement': _modePaiementBrouillon,
```

### 4. Chargement du brouillon (ligne 160)
Le mode de paiement est restauré depuis le brouillon:
```dart
_modePaiementBrouillon = donnees['mode_paiement'] as String?;
```

### 5. Validation avant soumission (lignes 831-837)
Avant de soumettre la commande, le système vérifie que le mode de paiement est sélectionné:
```dart
if (_modePaiementBrouillon == null) {
  // Affiche une erreur
  return;
}
```

## PROCÉDURE DE TEST - Étape par étape

### ÉTAPE 1: BUILD DE L'APK
```bash
cd C:\Users\bertr\project\DIVINA-LLC
flutter clean
flutter pub get
flutter build apk --release
```

L'APK devrait être généré sans erreur à: `build/app/outputs/flutter-apk/app-release.apk`

### ÉTAPE 2: INSTALLER L'APK
```bash
flutter install build/app/outputs/flutter-apk/app-release.apk
```

Ou installer manuellement sur un appareil/émulateur Android.

### ÉTAPE 3: TEST - Création de commande simple

**Objectif**: Vérifier que le formulaire de création affiche le champ "Mode de paiement"

**Actions**:
1. Ouvrir l'application
2. Se connecter en tant que PROPRIÉTAIRE
3. Aller à la page "Commandes Vente"
4. Cliquer sur "CRÉER UNE COMMANDE"

**Résultats attendus**:
- ✓ Le formulaire s'affiche avec:
  - Champ "Nom du client" (obligatoire)
  - Champ "Téléphone" (optionnel)
  - Champ "Adresse de livraison" (obligatoire)
  - **NOUVEAU**: Champ "Mode de paiement *" (obligatoire) avec dropdown
  - Section "Articles"

### ÉTAPE 4: TEST - Validation du mode de paiement

**Objectif**: Vérifier que le champ est obligatoire

**Actions**:
1. Remplir:
   - Nom du client: "Test Client"
   - Adresse: "123 Rue Test"
2. Ajouter un article
3. Ne PAS sélectionner un mode de paiement
4. Enregistrer en brouillon (cliquer "ENREGISTRER EN BROUILLON")
5. Soumettre la commande (cliquer "SOUMETTRE LA COMMANDE")

**Résultats attendus**:
- ✓ Message d'erreur: "Sélectionnez un mode de paiement."
- ✓ La commande n'est PAS soumise

### ÉTAPE 5: TEST - Sélection du mode de paiement

**Objectif**: Vérifier que le mode de paiement peut être sélectionné

**Actions**:
1. Remplir le formulaire comme avant
2. Cliquer sur le dropdown "Mode de paiement"
3. Sélectionner "Mobile Money"
4. Vérifier que "Mobile Money" est affiché dans le champ

**Résultats attendus**:
- ✓ Le dropdown s'ouvre avec 3 options
- ✓ Le mode de paiement sélectionné s'affiche
- ✓ Le champ n'est plus vide

### ÉTAPE 6: TEST - Sauvegarde en brouillon

**Objectif**: Vérifier que le mode de paiement est sauvegardé dans le brouillon

**Actions**:
1. Remplir le formulaire avec:
   - Nom du client: "Test Client Brouillon"
   - Adresse: "456 Rue Brouillon"
   - Mode de paiement: "Espèces"
   - Article: 1 unité de n'importe quel article
2. Cliquer "ENREGISTRER EN BROUILLON"

**Résultats attendus**:
- ✓ Message de succès: "Brouillon enregistré"
- ✓ La page se ferme et revient à la liste des commandes

### ÉTAPE 7: TEST - Restauration depuis brouillon

**Objectif**: Vérifier que le mode de paiement est restauré quand on recharge le brouillon

**Actions**:
1. Dans la liste des brouillons, cliquer sur le brouillon créé à l'étape 6
2. Vérifier que tous les champs sont restaurés

**Résultats attendus**:
- ✓ Nom du client: "Test Client Brouillon" ✓
- ✓ Adresse: "456 Rue Brouillon" ✓
- ✓ **Mode de paiement**: "Espèces" ✓ (IMPORTANT)
- ✓ Article: 1 unité ✓

### ÉTAPE 8: TEST - Soumission de commande avec mode de paiement

**Objectif**: Vérifier que la commande peut être soumise avec le mode de paiement

**Actions**:
1. Dans le brouillon restauré (étape 7):
2. Cliquer "SOUMETTRE LA COMMANDE"
3. Confirmer la soumission

**Résultats attendus**:
- ✓ Message de succès: "Commande [REF] créée..."
- ✓ La commande est créée et proposée pour livraison
- ✓ Pas d'erreur

### ÉTAPE 9: TEST - Pré-remplissage du client depuis publicité

**Objectif**: Vérifier que le "Nom du client" est pré-rempli depuis la publicité

**Actions**:
1. Aller à la section "Publicités"
2. Ouvrir une publicité qui a un "Nom du client" sauvegardé
3. Cliquer sur "CRÉER UNE COMMANDE"

**Résultats attendus**:
- ✓ Le champ "Nom du client" est pré-rempli avec le nom de la publicité
- ✓ Le champ "Mode de paiement" est visible et vide (à sélectionner)
- ✓ Les articles de la publicité sont pré-remplis

### ÉTAPE 10: TEST - Confirmation de livraison

**Objectif**: Vérifier que la commande créée avec un mode de paiement peut être livrée

**Actions**:
1. Depuis la liste des commandes, ouvrir la commande créée à l'étape 8
2. Vérifier que la commande est en attente de livraison
3. Accepter la livraison avec le livreur
4. Confirmer la livraison avec le mode de paiement

**Résultats attendus**:
- ✓ La commande se livre normalement
- ✓ Pas d'erreur liée au mode de paiement
- ✓ Le paiement est enregistré correctement

## CRITÈRES DE SUCCÈS GLOBAUX

Pour que cette fonctionnalité soit considérée comme complète et testée:

- [ ] Étape 1: Build sans erreur
- [ ] Étape 2: Installation réussie
- [ ] Étape 3: Le champ "Mode de paiement" apparaît sur le formulaire
- [ ] Étape 4: La validation fonctionne (erreur si non sélectionné)
- [ ] Étape 5: Le dropdown fonctionne et permet la sélection
- [ ] Étape 6: La sauvegarde en brouillon réussit
- [ ] Étape 7: Le mode de paiement est restauré depuis le brouillon
- [ ] Étape 8: La soumission fonctionne
- [ ] Étape 9: Le pré-remplissage du client fonctionne
- [ ] Étape 10: La livraison fonctionne normalement

## DÉPANNAGE

Si vous rencontrez des problèmes:

### "Le champ Mode de paiement n'apparaît pas"
- Vérifier que vous avez bien exécuté `flutter clean` et `flutter pub get`
- Vérifier que l'APK est bien compilé et installé (l'ancien APK peut être en cache)

### "Erreur lors de la sauvegarde du brouillon"
- Vérifier que vous avez sélectionné un mode de paiement
- Vérifier que vous avez au moins un article dans la commande
- Vérifier la connexion réseau

### "Le mode de paiement ne se restaure pas"
- Vérifier que le brouillon a bien été sauvegardé (message de succès)
- Vérifier que vous recharger le brouillon correct (regarder la date)

### "La soumission échoue"
- Vérifier que vous avez sélectionné un mode de paiement
- Vérifier que vous avez affecté la commande à un employé (si PROPRIÉTAIRE)
- Vérifier que vous avez au moins un article

## NOTES IMPORTANTES

1. Le "Mode de paiement" est sélectionné au moment de la création du brouillon, mais n'est VRAIMENT enregistré que lors de la confirmation de la livraison (dans la colonne `paiement` de la table `commandes_vente`).

2. Le "Nom du client" a été pré-rempli depuis la publicité via le paramètre `clientInitial` - cette fonctionnalité était déjà implémentée.

3. Le "Bouton Rejeter en double" mentionné dans la demande initiale n'a pas été trouvé dans le code actuel. Il y a seulement:
   - 1 bouton "REJETER LA COMMANDE" (validation)
   - 1 bouton "REJETER LA LIVRAISON" (livraison)
   - 1 bouton "REJETER" (motif - dans dialog)

4. Pas de migration SQL n'était nécessaire car les données sont stockées dans le brouillon (table `brouillons_vente`), pas dans la commande elle-même.

## CONCLUSION

Si tous les tests passent, le changement est complet et prêt pour la production.
