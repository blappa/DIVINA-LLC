# Guide Complet de Test des 10 Bugs - v1.6.16

**APK**: `releases_final/divina-v1.6.16-bug-fixes.apk`  
**Date**: 6 Décembre 2026  
**Durée Estimée**: 2-3 heures de test complet

---

## 👤 Préalables - Connexions de Test

### Comptes Utilisateurs
```
Propriétaire:
  Email: proprietaire@test.com
  Mot de passe: Test@123456
  Rôle: PROPRIETAIRE

Gestionnaire:
  Email: gestionnaire@test.com
  Mot de passe: Test@123456
  Rôle: GESTIONNAIRE

Vendeur:
  Email: vendeur@test.com
  Mot de passe: Test@123456
  Rôle: VENDEUR
```

### Vérifications Préalables
- [ ] APK installée sur Android device ou émulateur
- [ ] Connexion internet stable
- [ ] Base de données Supabase en ligne
- [ ] Articles et fournisseurs existent dans le catalogue
- [ ] Comptes de test actifs

---

## 🧪 Test 1: Bug 0 - Solde Compte Espèce

**Objectif**: Vérifier que le solde compte ESPECE se met à jour quand une commande en ESPECES est livrée+confirmée

**Prérequis**:
- Connexion en tant que PROPRIETAIRE
- Au moins 2 articles en stock
- Solde ESPECE initial noté

**Étapes**:

1. **Aller au Tableau de Bord**
   - Vérifier "Solde Espèces" (ex: 50000 FCFA)
   - Noter ce montant: `SOLDE_INITIAL = 50000`

2. **Créer une Nouvelle Commande Vente**
   - Menu → "Nouvelle Commande Vente"
   - Remplir:
     - Nom Client: "TEST CLIENT 0"
     - Téléphone: "123456789"
     - Adresse: "TEST ADDRESS"
   - Ajouter 2 articles:
     - Article 1: Quantité 2, Prix 10000 FCFA
     - Article 2: Quantité 1, Prix 5000 FCFA
     - **Total: 25000 FCFA**
   - Choisir Mode de Paiement: **ESPECES**
   - Enregistrer

3. **Vérifier Ventes du Jour**
   - Tableau de Bord → Section "Ventes du Jour"
   - Vérifier "Montant Total": +25000 FCFA

4. **Marquer Commande LIVREE**
   - Ouvrir la commande créée
   - Marquer "LIVREE"
   - Marquer "CONFIRMEE"
   - Enregistrer

5. **Vérifier Solde Compte Espèce**
   - Tableau de Bord → "Solde Espèces"
   - **Comportement attendu**: `SOLDE_INITIAL + 25000`
   - **Bug si**: `SOLDE_INITIAL` (ne change pas)

**Résultat Attendu**:
```
✅ Solde Espèces augmente de 25000 FCFA
✅ Ventes du jour augmente de 25000 FCFA
✅ Profit du jour augmente
✅ Historique Tresorerie enregistre le mouvement
```

**Résultat Réel**:
- [ ] Solde Espèces: **__________ FCFA** (attendu: `SOLDE_INITIAL + 25000`)
- [ ] Ventes du jour: **__________ FCFA** (attendu: +25000)
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 2: Bug 1 - Bouton "Rejeter" en Double

**Objectif**: Vérifier qu'il n'existe qu'UN SEUL bouton "REJETER LA COMMANDE"

**Prérequis**:
- Connexion en tant que PROPRIETAIRE
- Une commande en statut "EN_ATTENTE"

**Étapes**:

1. **Créer Commande en Attente**
   - Menu → "Nouvelle Commande Vente"
   - Remplir:
     - Nom Client: "TEST REJECT"
     - Ajouter 1 article
   - Enregistrer (reste "EN_ATTENTE")

2. **Ouvrir la Commande**
   - Cliquer sur la commande
   - Vérifier l'état: **EN_ATTENTE**

3. **Chercher Boutons REJETER**
   - Dérouler la page jusqu'au bas
   - **Chercher**: "REJETER LA COMMANDE"
   - **Compter**: Nombre de boutons avec ce texte

**Résultat Attendu**:
```
✅ 1 seul bouton "REJETER LA COMMANDE"
❌ BUG si: 2 boutons identiques
```

**Résultat Réel**:
- [ ] Nombre de boutons "REJETER LA COMMANDE": **___ (attendu: 1)**
- [ ] Statut: **✅ OK** / **❌ EN DOUBLE**

**Si DOUBLE**: Screenshot + décrire position (bottom-sheet, menu 3 points, etc.)

---

## 🧪 Test 3: Bug 2 - Fournisseur sur Articles

**Objectif**: Vérifier que colonne "Fournisseur" s'affiche pour chaque article

**Prérequis**:
- Articles existants avec fournisseurs assignés

**Étapes**:

1. **Aller à "Articles et Stock"**
   - Menu → "Articles et Stock"

2. **Vérifier Affichage Articles**
   - Chercher colonne/champ: **"Fournisseur"**
   - Pour chaque article, vérifier:
     - **Colonne affiche**: Le nom du fournisseur (ex: "Fournisseur ABC")
     - **Devise**: Affichée correctement (USD ou FCFA)

**Articles Testés**:

| Article | Fournisseur Attendu | Fournisseur Affichage | Devise | ✅/❌ |
|---------|-------------------|----------------------|--------|-------|
| *Article 1* | | | | |
| *Article 2* | | | | |
| *Article 3* | | | | |

**Résultat Attendu**:
```
✅ Colonne "Fournisseur" visible
✅ Chaque article affiche son fournisseur
✅ Devise correcte par localisation fournisseur
```

**Résultat Réel**: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 4: Bug 3 - Menu 3 Points Caché (Commande Livrée)

**Objectif**: Vérifier que menu 3 points NE s'affiche PAS si commande "LIVREE+CONFIRMEE" (sauf propriétaire)

**Prérequis**:
- Une commande LIVREE + CONFIRMEE
- 2 rôles: PROPRIETAIRE et GESTIONNAIRE

**Étapes**:

1. **Connexion PROPRIETAIRE**
   - Ouvrir une commande LIVREE+CONFIRMEE
   - Vérifier le coin sup-droit: Menu 3 points (⋮)
   - **Attendu**: Menu VISIBLE (propriétaire peut toujours accéder)

2. **Chercher Menu 3 Points**
   - Menu 3 points contient: "Modifier", "Demander retour", "Supprimer"
   - **Attendu**: Menu affiche au moins "Demander retour"

3. **Se Reconnecter GESTIONNAIRE**
   - Logout du propriétaire
   - Login gestionnaire
   - Ouvrir la MÊME commande LIVREE+CONFIRMEE
   - Vérifier coin sup-droit: Menu 3 points (⋮)
   - **Attendu**: Menu **CACHE** (gestionnaire ne peut pas accéder)

**Résultat Attendu**:
```
✅ Propriétaire: Menu 3 points VISIBLE
✅ Gestionnaire: Menu 3 points CACHE
```

**Résultat Réel**:
- [ ] Propriétaire - Menu visible: **OUI / NON**
- [ ] Gestionnaire - Menu caché: **OUI / NON**
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 5: Bug 4 - Propriétaire Peut Demander Retour

**Objectif**: Vérifier que propriétaire peut cliquer "Demander le retour" sans erreur

**Prérequis**:
- Une commande LIVREE
- Propriétaire connecté
- Livrée depuis moins de 2 jours

**Étapes**:

1. **Ouvrir Commande LIVREE**
   - Chercher une commande avec statut "LIVREE"
   - Vérifier date livraison: moins de 2 jours

2. **Menu 3 Points → "Demander le retour"**
   - Cliquer menu 3 points (⋮)
   - Cliquer "Demander le retour"

3. **Remplir Formulaire Retour**
   - Motif: "Article défectueux"
   - Pour chaque produit: Prendre photo (caméra ou fichier)
   - Soumettre

4. **Vérifier Pas d'Erreur**
   - Pas d'erreur: `StorageException(...403...)`
   - Statut devient: `RETOUR_DEMANDE`

**Résultat Attendu**:
```
✅ Formulaire retour accessible
✅ Photos uploadées sans erreur
✅ Statut devient RETOUR_DEMANDE
❌ Pas d'erreur 403 StorageException
```

**Résultat Réel**:
- [ ] Formulaire accessible: **OUI / NON**
- [ ] Erreur 403: **OUI / NON** (ne devrait pas avoir)
- [ ] Statut après soumission: **__________ (attendu: RETOUR_DEMANDE)**
- [ ] Statut: **✅ OK** / **❌ ERREUR 403**

---

## 🧪 Test 6: Bug 5 - RLS Retour - Pas d'Erreur 403

**Objectif**: Vérifier que gestionnaire peut aussi demander retour sans erreur 403

**Prérequis**:
- Connexion en tant que GESTIONNAIRE
- Une commande LIVREE
- Affectée au gestionnaire

**Étapes**:

1. **Se Connecter GESTIONNAIRE**
   - Login: gestionnaire@test.com

2. **Ouvrir Commande LIVREE**
   - Chercher commande affectée au gestionnaire
   - Statut: LIVREE

3. **Menu 3 Points → "Demander le retour"**
   - Cliquer menu (⋮)
   - Cliquer "Demander le retour"

4. **Remplir et Soumettre**
   - Motif: "Test retour"
   - Prendre photos pour chaque produit
   - Soumettre

5. **Vérifier Pas d'Erreur 403**
   - Vérifier notification: "Retour demandé"
   - Vérifier statut: RETOUR_DEMANDE

**Résultat Attendu**:
```
✅ Formulaire accessible pour gestionnaire
✅ Pas d'erreur 403 StorageException
✅ Statut devient RETOUR_DEMANDE
```

**Résultat Réel**:
- [ ] Erreur 403: **OUI / NON** (ne devrait pas avoir)
- [ ] Statut après soumission: **__________ (attendu: RETOUR_DEMANDE)**
- [ ] Statut: **✅ OK** / **❌ ERREUR 403**

---

## 🧪 Test 7: Bug 6 - Retour Reverse Financiers

**Objectif**: Vérifier que retourner une commande reverse les soldes et ventes du jour

**Prérequis**:
- Commande en statut RETOUR_DEMANDE (avec photos retour)
- Propriétaire connecté

**Étapes**:

1. **Note Soldes Initiaux**
   - Tableau de Bord
   - Solde Especes: `SOLDE_AVANT = ___`
   - Ventes du jour: `VENTES_AVANT = ___`
   - Profit du jour: `PROFIT_AVANT = ___`

2. **Propriétaire Autorise Impression**
   - Menu 3 points → "Autoriser l'impression"
   - Statut devient: IMPRESSION_CODE_BARRE

3. **Gestionnaire Imprime Étiquettes**
   - Se reconnecter en tant que GESTIONNAIRE
   - Ouvrir la commande
   - Menu 3 points → "Imprimer les étiquettes et terminer le retour"
   - Confirmer impression

4. **Vérifier Reversal Financiers**
   - Tableau de Bord → Solde Especes
   - **Attendu**: `SOLDE_AVANT - MONTANT_COMMANDE`
   - Tableau de Bord → Ventes du jour
   - **Attendu**: `VENTES_AVANT - MONTANT_COMMANDE`
   - Profit du jour
   - **Attendu**: `PROFIT_AVANT - MARGE`

**Résultat Attendu**:
```
✅ Solde Espèce DIMINUE
✅ Ventes du jour DIMINUE
✅ Profit du jour DIMINUE
✅ Stock augmente (articles réintégrés)
✅ Historique Tresorerie enregistre le RETRAIT
```

**Résultat Réel**:
- [ ] Solde avant: **__________ FCFA**
- [ ] Solde après: **__________ FCFA** (attendu: moins montant)
- [ ] Ventes avant: **__________ FCFA**
- [ ] Ventes après: **__________ FCFA** (attendu: moins montant)
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 8: Bug 7 - Modifier Articles à Valider

**Objectif**: Vérifier que propriétaire peut modifier articles dans une commande "EN_ATTENTE"

**Prérequis**:
- Commande en statut EN_ATTENTE
- Propriétaire connecté

**Étapes**:

1. **Créer Commande EN_ATTENTE**
   - Gestionnaire crée commande
   - Statut: EN_ATTENTE

2. **Propriétaire Ouvre Commande**
   - Login propriétaire
   - Ouvrir la commande EN_ATTENTE
   - Menu 3 points → "Modifier"

3. **Ajouter Article**
   - Chercher "Ajouter un article"
   - Ajouter 1 article supplémentaire
   - Vérifier total augmente

4. **Supprimer Article**
   - Chercher un article existant
   - Cliquer supprimer (icône poubelle)
   - Vérifier total diminue

5. **Valider Modifications**
   - Enregistrer
   - Vérifier statut reste EN_ATTENTE ou passe EN_VALIDATION

6. **Vérifier Historique**
   - Ouvrir commandes_vente_lignes en base
   - Vérifier version history conservée

**Résultat Attendu**:
```
✅ Propriétaire peut ajouter articles
✅ Propriétaire peut supprimer articles
✅ Total recalculé correctement
✅ Historique conservé
✅ Gestionnaire reçoit notification
```

**Résultat Réel**:
- [ ] Articles peuvent être ajoutés: **OUI / NON**
- [ ] Articles peuvent être supprimés: **OUI / NON**
- [ ] Total recalculé: **OUI / NON**
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 9: Bug 8 - Nom Client Publicité

**Objectif**: Vérifier que nom client publicité s'envoie à nouvelle commande

**Prérequis**:
- Articles en stock
- Gestionnaire/Propriétaire connecté

**Étapes**:

1. **Créer Publicité avec Nom Client**
   - Menu → "Publicité"
   - Bouton "Créer publicité"
   - Nom publicité: "PROMO TEST"
   - Sélectionner 3 articles
   - **Nom client**: "ABC CORP SARL"
   - Enregistrer

2. **Ouvrir Publicité**
   - Chercher "PROMO TEST" dans liste
   - Cliquer pour ouvrir

3. **Panier → Créer Commande**
   - Chercher icône panier
   - Cliquer "Créer une commande"
   - Vérifier page "Nouvelle Commande" ouvre

4. **Vérifier Champ Nom Client Pré-Rempli**
   - Champ "Nom client" doit afficher: **"ABC CORP SARL"**
   - Articles pré-sélectionnés (3 articles)

**Résultat Attendu**:
```
✅ Publicité s'ouvre
✅ Panier affiche articles sélectionnés
✅ Bouton "Créer commande" ouvre formulaire
✅ Champ "Nom client" pré-rempli avec "ABC CORP SARL"
```

**Résultat Réel**:
- [ ] Champ nom client pré-rempli: **OUI / NON**
- [ ] Contenu: **__________ (attendu: ABC CORP SARL)**
- [ ] Articles pré-sélectionnés: **OUI / NON**
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 🧪 Test 10: Bug 9 - Checkmark Immuable Dépense

**Objectif**: Vérifier que checkmark pour validation dépense devient immuable après checkmark

**Prérequis**:
- Connexion en tant que PROPRIETAIRE
- Dépense existante en attente validation

**Étapes**:

1. **Aller à Page Dépenses**
   - Menu → "Dépenses"
   - Chercher dépense avec statut "EN_ATTENTE_PROPRIETAIRE"

2. **Clquer Checkmark (✓)**
   - Chercher icône checkmark vert à droite de la dépense
   - Cliquer checkmark

3. **Vérifier Checkmark Immuable**
   - Checkmark doit devenir **grisé/désactivé**
   - Impossible de cliquer à nouveau

4. **Vérifier Bouton Supprimer**
   - Bouton supprimer (poubelle) doit rester actif
   - Peut toujours supprimer la dépense

5. **Vérifier Statut**
   - Statut dépense devient: **VALIDEE**

**Résultat Attendu**:
```
✅ Checkmark cliquable avant validation
✅ Checkmark immuable après validation
✅ Bouton supprimer reste actif
✅ Statut devient VALIDEE
```

**Résultat Réel**:
- [ ] Checkmark immuable après clic: **OUI / NON**
- [ ] Bouton supprimer actif: **OUI / NON**
- [ ] Statut après: **__________ (attendu: VALIDEE)**
- [ ] Statut: **✅ OK** / **❌ ECHEC**

---

## 📊 Résumé Final des Tests

| Bug # | Nom | Statut Test | Notes |
|-------|-----|------------|-------|
| **0** | Solde compte espèce | ✅ / ❌ | |
| **1** | Bouton rejeter double | ✅ / ❌ | |
| **2** | Fournisseur affichage | ✅ / ❌ | |
| **3** | Menu 3 points caché | ✅ / ❌ | |
| **4** | Propriétaire retour | ✅ / ❌ | |
| **5** | RLS retour 403 | ✅ / ❌ | |
| **6** | Retour reversal | ✅ / ❌ | |
| **7** | Modifier articles | ✅ / ❌ | |
| **8** | Nom client publicité | ✅ / ❌ | |
| **9** | Checkmark immuable | ✅ / ❌ | |

**Résumé**:
- Bugs ✅ OK: ____ / 10
- Bugs ❌ ECHEC: ____ / 10

**APK Statut**: **✅ PRODUCTION READY** / **❌ NEEDS FIXES**

---

## 🐛 Regressions Testées

- [ ] Création commande normale (non-espèces)
- [ ] Modification commande
- [ ] Suppression commande
- [ ] Workflow livraison complet
- [ ] Gestion des articles
- [ ] Statistiques
- [ ] Dépenses (toutes les fonctionnalités)
- [ ] Publicités
- [ ] Connexion/Logout
- [ ] Performance générale

**Regressions Trouvées**:
1. ___________
2. ___________
3. ___________

---

**Test Réalisé par**: _________________  
**Date**: _________________  
**Durée**: _________________  
**Remarques Générales**: _________________________________________________

