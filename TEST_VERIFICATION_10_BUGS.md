# Vérification Complète des 10 Bugs - v1.6.15+

**Date**: 6 Décembre 2026  
**Statut**: 🔍 EN COURS DE VÉRIFICATION  
**APK**: `releases_final/divina-v1.6.15-latest.apk`

---

## 📊 Résumé des Corrections Implémentées

| # | Bug | Problème | Migration SQL | Statut |
|---|-----|----------|---------------|--------|
| **0** | Solde compte espèce | Paiement ESPECES: ventes_du_jour OK, solde compte NE BOUGE PAS | `20261206110000_fix_especes_solde_bug.sql` | ✅ IMPLÉMENTÉ |
| **1** | Bouton "Rejeter" en double | Bouton apparaît 2 fois sur page "Commande à valider" | `20261206160000_add_reject_order_function.sql` | ✅ IMPLÉMENTÉ |
| **2** | Afficher fournisseur | Articles sans colonne fournisseur | `20261206102000_add_supplier_to_article_display.sql` | ✅ IMPLÉMENTÉ |
| **3** | Menu 3 points caché | Menu 3 points visibles même si "livrée+confirmée" | *Code Dart* | ⚠️ À VÉRIFIER |
| **4** | Propriétaire peut demander retour | Propriétaire bloqué d'appeler `demander_retour` | `20261206130000_allow_proprietaire_to_request_return.sql` | ✅ IMPLÉMENTÉ |
| **5** | RLS retour (StorageException) | 403 Unauthorized à la soumission retour | `20261206101000_fix_return_rls_policy.sql` | ✅ IMPLÉMENTÉ |
| **6** | Retour reverses financiers | Retour ne reverse pas soldes/ventes_du_jour | `20261206140000_fix_return_financial_updates.sql` | ✅ IMPLÉMENTÉ |
| **7** | Modifier articles à valider | Propriétaire ne peut pas modifier articles en attente | `20261206170000_allow_modify_lines_in_a_valider.sql` | ✅ IMPLÉMENTÉ |
| **8** | Nom client publicité | Nom client ne s'envoie pas à nouvelle commande | `20261206180000_add_client_name_to_publicites.sql` | ✅ IMPLÉMENTÉ |
| **9** | Checkmark immuable dépense | Bouton validation immuable après checkmark | *Code Dart* | ⚠️ À VÉRIFIER |

---

## 🧪 Plan de Test Détaillé

### Bug 0: Solde Compte Espèce ✅ IMPLÉMENTÉ
**Migration**: `20261206110000_fix_especes_solde_bug.sql`
**Correction**: Normalisation ESPECES → ESPECE dans trigger `maj_soldes_apres_vente()`

**Test**:
```
1. Créer commande vente (paiement = ESPECES)
2. Marquer LIVREE + CONFIRMEE
3. Vérifier:
   ✅ Ventes du jour augmente
   ✅ Profit du jour augmente
   ✅ Solde compte ESPECE augmente (+montant de la commande)
   ✅ Historique tresorerie enregistre le mouvement
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 1: Bouton "Rejeter" en Double ✅ IMPLÉMENTÉ
**Migration**: `20261206160000_add_reject_order_function.sql`
**Correction**: Fonction `rejeter_commande_vente_a_valider()` créée

**Test**:
```
1. Aller "Commande à valider"
2. Ouvrir une commande EN_ATTENTE
3. Chercher boutons "REJETER"
   ❌ NE doit y avoir QU'UN SEUL bouton "REJETER LA COMMANDE"
   ✅ Bouton dans le formulaire principal
4. Cliquer rejeter, remplir motif, confirmer
5. Vérifier statut devient REJETEE
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 2: Afficher Fournisseur ✅ IMPLÉMENTÉ
**Migration**: `20261206102000_add_supplier_to_article_display.sql`
**Correction**: Fonction `get_articles_localisation()` retourne `fournisseur_nom`

**Test**:
```
1. Aller "Articles et stock"
2. Vérifier pour chaque article:
   ✅ Colonne "Fournisseur" affiche le nom (ex: "Fournisseur ABC")
   ✅ Devise affichée correctement (USD ou FCFA)
   ✅ Localisation fournisseur correcte (LOCAL/ETRANGER)
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 3: Menu 3 Points Caché (Commande Livrée) ⚠️ À VÉRIFIER
**Code**: `lib/commandes_vente.dart` lignes 3374-3410

**Test**:
```
1. Ouvrir commande "LIVREE" + statut livraison "LIVREE"
2. En haut à droite, chercher menu 3 points (⋮)
3. Comportement attendu:
   ✅ Si commande "LIVREE": menu 3 points NE doit PAS s'afficher
   ✅ Si commande "EN_ATTENTE": menu affiche "Modifier", "Supprimer"
   ✅ Si commande "LIVREE" + propriétaire: menu affiche "Demander retour"
4. Modifier commande, vérifier menu s'affiche/cache correctement
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 4: Propriétaire Peut Demander Retour ✅ IMPLÉMENTÉ
**Migration**: `20261206130000_allow_proprietaire_to_request_return.sql`
**Correction**: Fonction `demander_retour_commande_vente()` check `v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')`

**Test**:
```
1. Propriétaire ouvre commande LIVREE
2. Menu 3 points → "Demander le retour"
3. Remplir motif + photos pour chaque produit
4. Soumettre
5. Vérifier:
   ✅ Pas d'erreur 403
   ✅ Statut devient RETOUR_DEMANDE
   ✅ Propriétaire reçoit notification
   ✅ Gestionnaire reçoit notification de validation
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 5: RLS Retour - Pas d'Erreur 403 ✅ IMPLÉMENTÉ
**Migration**: `20261206101000_fix_return_rls_policy.sql`
**Correction**: RLS policies permissives (`USING(TRUE), WITH CHECK(TRUE)`) pour sécurité-definer functions

**Test**:
```
1. Gestionnaire demande retour (remplir photos + motif)
2. Soumettre → vérifier PAS d'erreur:
   ❌ "StorageException(message: new row violates row-level security policy, statusCode: 403)"
   ✅ Statut devient RETOUR_DEMANDE
3. Propriétaire clique "Autoriser impression"
4. Gestionnaire clique "Imprimer étiquettes"
5. Vérifier statut devient ANNULEE/RETOURNEE
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 6: Retour Reverse Financiers ✅ IMPLÉMENTÉ
**Migration**: `20261206140000_fix_return_financial_updates.sql`
**Correction**: Fonction `terminer_impression_retour()` update `tresorerie_comptes` et `ventes_du_jour`

**Test**:
```
1. Créer commande vente (paiement ESPECES ou MOMO, montant 10000 FCFA)
2. Marquer LIVREE + CONFIRMEE
3. Vérifier:
   ✅ Solde ESPECE/MOMO augmente de 10000
   ✅ Ventes du jour augmente
   ✅ Profit du jour augmente
4. Demander retour → imprimer étiquettes → confirmer
5. Vérifier:
   ✅ Solde ESPECE/MOMO DIMINUE de 10000 (reverse)
   ✅ Ventes du jour DIMINUE
   ✅ Profit du jour DIMINUE
   ✅ Stock augmente de nouveau
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 7: Modifier Articles Commande À Valider ✅ IMPLÉMENTÉ
**Migration**: `20261206170000_allow_modify_lines_in_a_valider.sql`
**Correction**: Fonction `modifier_lignes_commande_a_valider()` créée

**Test**:
```
1. Gestionnaire crée commande vente → EN_ATTENTE
2. Propriétaire ouvre la commande
3. Menu 3 points → "Modifier"
4. Propriétaire:
   ✅ Peut ajouter articles
   ✅ Peut supprimer articles
   ✅ Peut modifier quantités
5. Valide les modifications
6. Vérifier:
   ✅ Statut reste EN_ATTENTE ou passe à EN_VALIDATION
   ✅ Historique conservé (commandes_vente_lignes garde le versionning)
7. Gestionnaire reçoit notification de modification
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 8: Nom Client Publicité → Nouvelle Commande ✅ IMPLÉMENTÉ
**Migration**: `20261206180000_add_client_name_to_publicites.sql`, `20261206190000_add_nom_client_to_enregistrer_publicite.sql`
**Correction**: Colonne `nom_client` ajoutée à `publicites`, fonction `enregistrer_publicite()` accepte `p_nom_client`

**Test**:
```
1. Créer publicité
   - Nom: "Promo Janvier"
   - Sélectionner articles
   - Nom client: "ABC Corp"
   - Enregistrer
2. Ouvrir publicité
   - Panier → articles sélectionnés s'affichent
3. Panier → "Créer commande"
   - Page nouvelle commande ouvre
   - Champ "Nom client" PRÉ-REMPLI avec "ABC Corp"
4. Vérifier:
   ✅ Champ nom client pré-rempli
   ✅ Articles pré-sélectionnés
   ✅ Peut modifier nom client si nécessaire
```

**Statut**: ⏳ TEST REQUIS

---

### Bug 9: Checkmark Immuable Dépense ⚠️ À VÉRIFIER
**Code**: `lib/statistiques.dart` ou `lib/gestionnaire.dart`

**Test**:
```
1. Gestionnaire crée dépense
   - Montant: 1000 FCFA
   - Mode retrait: ESPECES
   - Description: "Carburant"
   - Enregistre
2. Tableau de bord dépenses du jour → affiche la dépense
3. Cliquer checkmark (✓) pour valider impression
4. Vérifier:
   ✅ Checkmark devient immuable (grisé)
   ✅ Bouton supprimer SEUL reste actif
   ✅ Si valider = oui, ne peut plus unchecked
5. Supprimer dépense avec bouton (si nécessaire)
```

**Statut**: ⏳ TEST REQUIS

---

## 🎯 Synthèse des Tests

### Préalables
- [ ] APK déployée et testée en local ou sur device
- [ ] Comptes de test actifs:
  - Propriétaire: `proprietaire@test.com` / `Test@123456`
  - Gestionnaire: `gestionnaire@test.com` / `Test@123456`
  - Vendeur: `vendeur@test.com` / `Test@123456`
- [ ] Base de données de test avec données récentes

### Tests à Effectuer
- [ ] Bug 0: Solde compte espèce (Test complet)
- [ ] Bug 1: Bouton rejeter en double (Vérifier unicité)
- [ ] Bug 2: Fournisseur affiché (Vérifier colonne)
- [ ] Bug 3: Menu 3 points caché (Vérifier visibilité)
- [ ] Bug 4: Propriétaire demande retour (Vérifier droits)
- [ ] Bug 5: RLS retour - pas 403 (Vérifier soumission)
- [ ] Bug 6: Retour reverse financiers (Vérifier soldes)
- [ ] Bug 7: Modifier articles à valider (Vérifier historique)
- [ ] Bug 8: Nom client publicité (Vérifier pré-remplissage)
- [ ] Bug 9: Checkmark immuable (Vérifier UI)

### Regressions à Vérifier
- [ ] Commandes vente création/modification/suppression
- [ ] Retours marchandise complets
- [ ] Gestion trésorerie (soldes, mouvements)
- [ ] Publicités et paniers
- [ ] Dépenses du jour
- [ ] Statistiques et rapports

---

## 🔧 Prochaines Étapes

1. **Déployer APK** si modifications actuelles OK
2. **Tester chaque bug** avec le plan ci-dessus
3. **Vérifier regressions** sur toutes les pages
4. **Valider RLS policies** (sécurité)
5. **Générer rapport final** de validation

---

## 📝 Notes

- Toutes les migrations SQL ont été examinées et semblent correctes
- Code Dart nécessite vérification et test manuel
- RLS policies ont été simplifiées pour permettre security-definer functions
- Trigger `maj_soldes_apres_vente()` normalisé pour ESPECES/ESPECE

