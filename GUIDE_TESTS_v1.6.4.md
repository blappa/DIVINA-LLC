# 🚀 Guide d'Installation et de Test - DIVINA LLC v1.6.4

## 📱 Installation Android (APK)

### Prérequis
- Appareil Android 5.0+ (API 21 minimum)
- USB activé et Mode débogage activé (Paramètres > À propos > Compiler 7 fois)
- ADB installé (SDK Platform Tools)

### Étapes d'installation

#### Option 1: Via ADB (Recommandé)
```bash
# Connecter l'appareil en USB
adb devices

# Installer l'APK
adb install releases_final/divina-v1.6.4.apk

# Vérifier l'installation
adb shell pm list packages | grep divina
```

#### Option 2: Transfert USB direct
1. Connecter l'appareil en USB
2. Copier `releases_final/divina-v1.6.4.apk` sur la carte SD
3. Ouvrir le gestionnaire de fichiers
4. Naviguer vers le fichier APK
5. Appuyer sur le fichier → "Installer"
6. Autoriser l'installation (Paramètres > Sécurité > Sources inconnues si nécessaire)

#### Option 3: Lancer directement depuis ADB
```bash
adb install -r releases_final/divina-v1.6.4.apk
adb shell am start -n com.example.divina_shopping/com.example.divina_shopping.MainActivity
```

### Vérification post-installation
- L'icône DIVINA apparaît sur l'écran d'accueil
- Pas de message d'erreur au lancement
- L'écran de connexion s'affiche

---

## 🌐 Déploiement Web (Netlify)

### Prérequis
- Compte Netlify connecté à votre GitHub
- Repo GitHub avec branche `bugfix/complete-audit-and-fixes`

### Étapes de déploiement

#### Option 1: Merge et auto-déploiement (Recommandé)
```bash
# Sur votre machine locale
cd C:\Users\bertr\project\DIVINA-LLC

# Vérifier que les changements sont sur la branche
git status

# Pousser vers GitHub (si pas déjà fait)
git push origin bugfix/complete-audit-and-fixes

# Sur GitHub: Créer une Pull Request et merger
# Netlify détecte le push et déploie automatiquement
```

#### Option 2: Déploiement manuel via Netlify
1. Aller sur https://app.netlify.com/
2. Sélectionner le site DIVINA
3. Aller dans "Deploys"
4. Cliquer "New site from Git"
5. Autoriser GitHub
6. Sélectionner le repo
7. Sélectionner la branche `bugfix/complete-audit-and-fixes`
8. Cliquer "Deploy site"

### Vérification post-déploiement
- Accéder à votre URL Netlify (ex: https://divina-llc.netlify.app)
- Vérifier que la page charge sans erreurs
- Ouvrir la Developer Console (F12) et vérifier qu'il n'y a pas d'erreurs rouges
- Tester la connexion
- Naviguer dans les différentes pages

---

## 🧪 Test Complet de l'Application

### 1️⃣ Tests de Connexion

#### Test: Authentification
```
✓ Accéder à l'application (web ou mobile)
✓ Ouvrir la page de connexion
✓ Entrer les identifiants du propriétaire
✓ Cliquer "Connexion"
✓ L'application doit afficher le dashboard propriétaire
✓ Pas d'erreur de connexion
```

**Profils de test**:
- **Propriétaire**: Accès complet + permissions de suppression/modification
- **Gestionnaire**: Accès limité + peut modifier/supprimer commandes EN_ATTENTE
- **Vendeur**: Accès limité + pas de permissions de modification/suppression

---

### 2️⃣ Tests du Problème #1: Boutons Modifier/Supprimer

#### Test: Page "Commandes de vente"

**Préparation**:
- Être connecté en tant que Propriétaire
- Avoir au moins une commande EN_ATTENTE

**Tests à effectuer**:

```
Test A: Bouton Modifier - Frais de livraison
├─ Ouvrir: Page "Commandes de vente"
├─ Sélectionner: Une commande EN_ATTENTE
├─ Cliquer: Menu (⋮)
├─ Résultat attendu: Option "Modifier" visible
├─ Cliquer: "Modifier"
├─ Résultat attendu: Modal pour modifier frais livraison s'ouvre
├─ Changer la valeur des frais
├─ Cliquer: "Valider"
└─ Résultat attendu: Frais modifiés, commande mise à jour

Test B: Bouton Supprimer
├─ Ouvrir: Page "Commandes de vente"
├─ Sélectionner: Une commande EN_ATTENTE
├─ Cliquer: Menu (⋮)
├─ Résultat attendu: Option "Supprimer" visible
├─ Cliquer: "Supprimer"
├─ Résultat attendu: Modal de confirmation s'affiche
├─ Cliquer: "Confirmer"
└─ Résultat attendu: Commande supprimée de la liste

Test C: Boutons invisibles - Autres statuts
├─ Ouvrir: Page "Commandes de vente"
├─ Chercher: Une commande NON EN_ATTENTE
├─ Cliquer: Menu (⋮)
└─ Résultat attendu: Options "Modifier" et "Supprimer" ABSENTES
```

**Résultat attendu**: 
- ✅ Bouton Modifier fonctionnel
- ✅ Bouton Supprimer fonctionnel
- ✅ Boutons invisibles pour autres statuts

---

### 3️⃣ Tests du Problème #2: Configuration

#### Test: Page "Configuration"

**Tests à effectuer**:

```
Test A: Ouverture de Configuration
├─ Être connecté en tant que Propriétaire
├─ Cliquer: Menu (⋮) en haut à droite
├─ Résultat attendu: Menu déroulant s'affiche
├─ Cliquer: "Configuration"
└─ Résultat attendu: Page Configuration s'ouvre sans erreur

Test B: Chargement des données
├─ Ouvrir: Page Configuration
├─ Résultat attendu: Les champs affichent les valeurs existantes
├─ Résultat attendu: Les champs sont modifiables
├─ Résultat attendu: Pas de message d'erreur

Test C: Modification et sauvegarde
├─ Ouvrir: Page Configuration
├─ Modifier: Au moins un champ
├─ Cliquer: "Sauvegarder"
└─ Résultat attendu: Message de succès, changements persistés
```

**Résultat attendu**: 
- ✅ Configuration s'ouvre
- ✅ Données chargées correctement
- ✅ Modifications sauvegardées

---

### 4️⃣ Tests du Problème #3: Soldes Trésorerie

#### Test: Calcul des soldes

**Préparation**:
- Être connecté en tant que Propriétaire
- Avoir des ventes avec statut "Livrée et confirmée"

**Tests à effectuer**:

```
Test A: Affichage des soldes
├─ Ouvrir: Page "Trésorerie" ou "Tableau de bord"
├─ Résultat attendu: Soldes affichés (non à zéro si ventes existent)
├─ Résultat attendu: Séparation ESPECES/MOMO/ORANGE_MONEY
└─ Résultat attendu: Total = somme des modes de paiement

Test B: Recalcul après nouvelle vente
├─ Note le solde actuel
├─ Créer: Une nouvelle vente
├─ Valider: La commande
├─ Marquer: Comme "Livrée et confirmée"
├─ Paiement: En ESPECES
├─ Ouvrir: Page Trésorerie
└─ Résultat attendu: Solde ESPECES augmenté du montant

Test C: Vérification par mode de paiement
├─ Vendre un article: 100€ en ESPECES
├─ Marquer LIVREE
├─ Vérifier: Solde ESPECES +100€
├─ Vendre un article: 50€ en MOMO
├─ Marquer LIVREE
└─ Vérifier: Solde MOMO +50€, ESPECES inchangé
```

**Résultat attendu**: 
- ✅ Soldes affichés correctement
- ✅ Recalcul après vente
- ✅ Séparation par mode de paiement

---

### 5️⃣ Tests de Permissions

#### Test: Gestionnaire vs Propriétaire

```
Test A: Gestionnaire - Modifier/Supprimer
├─ Connecté: En tant que Gestionnaire
├─ Ouvrir: Page "Commandes de vente"
├─ Sélectionner: Commande EN_ATTENTE du propriétaire
├─ Résultat attendu: Boutons "Modifier" et "Supprimer" VISIBLES
├─ Tester: Modifier frais livraison ✓
├─ Tester: Supprimer commande ✓
└─ Résultat attendu: Opérations fonctionnent

Test B: Gestionnaire - Commandes autres statuts
├─ Connecté: En tant que Gestionnaire
├─ Chercher: Commande NON EN_ATTENTE
├─ Résultat attendu: Boutons Modifier/Supprimer ABSENTS
└─ Résultat attendu: Pas d'accès de modification

Test C: Vendeur - Pas d'accès
├─ Connecté: En tant que Vendeur
├─ Ouvrir: Page "Commandes de vente"
├─ Sélectionner: N'importe quelle commande
├─ Résultat attendu: Pas de boutons Modifier/Supprimer
└─ Résultat attendu: Pas d'accès
```

**Résultat attendu**: 
- ✅ Propriétaire: Toutes les permissions
- ✅ Gestionnaire: Modifier/supprimer EN_ATTENTE uniquement
- ✅ Vendeur: Pas d'accès

---

## 🔍 Vérification des Erreurs

### Console du navigateur (Web)
```
Ouvrir: Développeur Tools (F12)
Aller: Onglet "Console"
Résultat attendu: Pas de messages d'erreur rouges
Accepté: Avertissements (warnings) mineurs
```

### Logs Supabase
```
1. Aller: https://app.supabase.com
2. Sélectionner: Votre projet DIVINA
3. Aller: Logs Explorer (ou Logs)
4. Résultat attendu: Pas d'erreurs SQL
5. Chercher: Erreurs d'authentification (auth_uid invalide)
```

### Logs Netlify
```
1. Aller: https://app.netlify.com
2. Sélectionner: Votre site DIVINA
3. Aller: Deploys → Logs
4. Résultat attendu: Pas d'erreurs de build
5. Résultat attendu: Status: Published
```

---

## 📊 Checklist de Validation

```
Compilation
☐ Flutter web build réussi
☐ Flutter APK build réussi
☐ Pas d'erreurs de compilation

Installation Android
☐ APK installé avec succès
☐ Application lance sans erreur
☐ Interface visible

Installation Web
☐ Site déployé sur Netlify
☐ Accessible via URL
☐ Page charge sans erreur

Connexion
☐ Login propriétaire fonctionne
☐ Login gestionnaire fonctionne
☐ Login vendeur fonctionne
☐ Pas d'erreur d'authentification

Problème #1: Modifier/Supprimer
☐ Bouton Modifier fonctionne
☐ Bouton Supprimer fonctionne
☐ Boutons visibles seulement EN_ATTENTE
☐ Propriétaire peut modifier/supprimer
☐ Gestionnaire peut modifier/supprimer
☐ Vendeur n'a pas accès

Problème #2: Configuration
☐ Configuration s'ouvre
☐ Données chargées
☐ Modifications sauvegardées

Problème #3: Soldes
☐ Soldes affichés (non zéro)
☐ Recalcul après vente
☐ Séparation ESPECES/MOMO/ORANGE_MONEY

Général
☐ Pas d'erreurs console
☐ Pas d'erreurs Supabase
☐ Pas d'erreurs Netlify
☐ Interface responsive (mobile + web)
```

---

## 🆘 Troubleshooting

### Problème: APK n'installe pas
```
Solution 1: Désinstaller la version précédente
$ adb uninstall com.example.divina_shopping

Solution 2: Réactiver Mode Développeur
Paramètres > À propos > Version logicielle > Compiler 7 fois
Paramètres > Options pour développeurs > Débogage USB

Solution 3: Utiliser l'option -r pour réinstaller
$ adb install -r releases_final/divina-v1.6.4.apk
```

### Problème: Web ne charge pas
```
Solution 1: Effacer le cache navigateur
Ctrl+Shift+Del → Effacer tout

Solution 2: Vérifier la connexion Internet
Ping google.com

Solution 3: Vérifier que Netlify a fini le déploiement
https://app.netlify.com → Vérifier statut "Published"
```

### Problème: Bouton Configuration ne fonctionne pas
```
Solution: Recharger l'application
- Mobile: Fermer et relancer l'app
- Web: F5 ou Ctrl+Shift+R (vider cache)

Si persiste:
- Vérifier la console (F12) pour les erreurs
- Vérifier que vous êtes connecté en propriétaire
```

### Problème: Soldes toujours à zéro
```
Solution 1: Vérifier qu'il y a des ventes "Livrée et confirmée"
- Créer une vente test
- Marquer comme "Livrée et confirmée"
- Recharger la page Trésorerie

Solution 2: Vérifier les migrations Supabase
- Aller: Supabase Dashboard → Migrations
- S'assurer que 20261205208000 et 20261205211000 sont "✓ Applied"
```

---

## 📞 Support et Debug

### Vérifications rapides
1. **Vérifier la branche correcte**:
   ```bash
   git branch
   # Résultat attendu: * bugfix/complete-audit-and-fixes
   ```

2. **Vérifier les migrations appliquées**:
   - Supabase Dashboard → SQL Editor
   - Exécuter: `SELECT version FROM _supabase_migrations;`
   - S'assurer que 20261205207000, 20261205208000, etc. sont listées

3. **Vérifier les fonctions RPC**:
   - Supabase Dashboard → SQL Editor
   - Exécuter: `SELECT proname FROM pg_proc WHERE proname LIKE '%supprimer%';`
   - Résultat attendu: `supprimer_commande_vente`

---

## ✅ Validation Finale

Après avoir complété tous les tests:

```
1. Cocher la checklist complètement
2. Documenter tout comportement inattendu
3. Si tout est OK: Projet validé et prêt pour production
4. Si problèmes: Contacter le support avec capture d'écran
```

---

**Version**: 1.6.4
**Date**: 2026-12-05
**Statut**: Prêt pour tests
