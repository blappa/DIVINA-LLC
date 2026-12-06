# Plan d'Améliorations Système - Version 1.6.14

**Date** : 2026-12-05  
**Branche** : bugfix/complete-audit-and-fixes  
**Statut** : 3/8 tâches complétées ✅

---

## ✅ TÂCHES COMPLÉTÉES

### 1️⃣ Menu 3 points commande vente
- **Statut** : ✅ DÉJÀ IMPLÉMENTÉ (détail à ligne 3181 de `lib/commandes_vente.dart`)
- **Fonctionnalités** :
  - `Modifier` : Réouvre la commande pré-remplie (appelle `_modifierCommande()`)
  - `Retour` : Annule la commande marquée comme livrée (appelle `_demanderRetour()`)
  - `Supprimer` : Supprime si EN_ATTENTE ou NON_LIVREE (appelle `_supprimerCommande()`)

### 2️⃣ Correction erreur suppression commande  
- **Statut** : ✅ MIGRATION CRÉÉE
- **Problème** : Fonction `supprimer_commande_vente()` utilisait `lignes_commande_vente` au lieu de `commandes_vente_lignes`
- **Solution** : Migration `20261205232000_fix_supprimer_commande_table_name.sql`
- **Effet** : Élimine l'erreur "relation does not exist" lors de la suppression

### 3️⃣ Soldes comptes + Ventes du jour
- **Statut** : ✅ MIGRATION EXISTANTE
- **Détails** : Migration `20261205230000_fix_trigger_statut_livree.sql` implémente :
  - **Au passage de LIVREE** : Augmente solde compte espèce/MOMO + incrémente ventes du jour
  - **À l'annulation** : Diminue solde + diminue stats ventes du jour
  - **Description obligatoire** : Migration `20261205231000_tresorerie_description_not_null.sql`

---

## ⏳ TÂCHES EN ATTENTE (5 items)

### 4️⃣ Retirer "Dernière vente du jour" du tableau de bord
**Priorité** : HAUTE  
**Impact** : UI/Dashboard  
**Fichiers concernés** :
- `lib/dernieres_ventes_dashboard.dart` - Widget principal
- `lib/proprietaire.dart` - Référence dashboard propriétaire
- `lib/gestionnaire.dart` - Référence dashboard gestionnaire (?)

**À faire** :
1. ✂️ Supprimer l'import du widget `DerniereVenteDashboard`
2. ✂️ Supprimer l'appel au widget dans le build des pages
3. ✂️ Optionnel : Supprimer le fichier `lib/dernieres_ventes_dashboard.dart`

**Fichier Widget** : `C:\Users\bertr\project\DIVINA-LLC\lib\dernieres_ventes_dashboard.dart`

---

### 5️⃣ Améliorer affichage TOPS photos (Statistiques)
**Priorité** : HAUTE  
**Impact** : UX/Statistiques  
**Changements** :
- **Avant** : Zoom sur une photo d'article
- **Après** : 
  - Galerie d'images (si plusieurs images)
  - Clic sur chaque image pour affichage plein écran
  - Swipe/Navigation entre images

**Fichiers concernés** :
- `lib/statistiques.dart` - Affichage principal des TOPS
- Possiblement une fonction qui crée les écrans de zoom

**À rechercher** : Widget de zoom ou modale photo dans TOPS

---

### 6️⃣ Retirer "Client le plus fidèle" des statistiques
**Priorité** : MOYENNE  
**Impact** : UI/Statistiques  
**Statut** : À localiser - pas de match trouvé dans grep

**À faire** :
1. 🔍 Localiser où s'affiche "Client le plus fidèle"
2. ✂️ Retirer le widget/section
3. ✂️ Supprimer la logique de calcul si elle existe

**Fichiers probables** :
- `lib/statistiques.dart`
- `lib/proprietaire.dart`

---

### 7️⃣ Améliorer historique mouvements (Trésorerie)
**Priorité** : MOYENNE  
**Impact** : UX/Trésorerie  
**Changements** :
- **Description** : Rendre obligatoire (20261205231000 déjà appliquée ✅)
- **Affichage** : Format actuel conservé + ajouter description au-dessus de la date
- **Exemple** :
  ```
  Versement
  Vente CV-261205-AD99F7      ← description
  05/12/2026 20:30            ← date/heure
  55,800 FCFA
  ```

**Fichiers concernés** :
- Possiblement `lib/statistiques.dart` ou page historique mouvements
- `supabase/migrations/20261205231000_tresorerie_description_not_null.sql` (description déjà NOT NULL)

---

### 8️⃣ Améliorer fonctionnalités publicités
**Priorité** : HAUTE  
**Impact** : UX/Ventes  
**Changements** :

#### A) Galerie articles sélectionnés en premier
- **Comportement** : Articles sélectionnés dans la publicité affichés en premier
- **Ordre** : Respecte l'ordre de sélection lors de la création
- **Après** : Reste des articles disponibles

#### B) Panier → Nouvelle commande
- **Comportement** : Clic sur "Panier" + "Créer commande" ouvre formulaire nouvelle commande
- **Champs** : Client, Téléphone, Adresse, Frais livraison, etc.
- **Pré-rempli** : Articles du panier transférés

**Fichiers concernés** :
- `lib/publicites.dart` - Affichage publicités
- `lib/commandes_vente.dart` - Formulaire nouvelle commande
- Possiblement une page panier

---

## 📊 RÉSUMÉ PROGRESS

| Tâche | Description | Statut | Priorité |
|-------|-------------|--------|----------|
| 1 | Menu 3 points vente | ✅ Fait | - |
| 2 | Fix suppression commande | ✅ Fait | - |
| 3 | Soldes + Ventes jour | ✅ Fait | - |
| 4 | Retirer "Dernière vente" | ⏳ TODO | HAUTE |
| 5 | TOPS photos galerie | ⏳ TODO | HAUTE |
| 6 | Retirer "Client fidèle" | ⏳ TODO | MOY |
| 7 | Historique mouvements | ⏳ TODO | MOY |
| 8 | Publicités + Panier | ⏳ TODO | HAUTE |

**Completion** : 37.5% (3/8)

---

## 🔄 NEXT STEPS

1. ✅ Appliquer migration `20261205232000_fix_supprimer_commande_table_name.sql` en prod
2. ✂️ Implémenter tâche 4 (Retirer "Dernière vente du jour")
3. 📸 Implémenter tâche 5 (Galerie photos TOPS)
4. 🛒 Implémenter tâche 8 (Publicités + panier)
5. 🧹 Implémenter tâche 6 (Retirer "Client fidèle")
6. 📋 Implémenter tâche 7 (Affichage mouvements)
7. 🏗️ Compiler APK v1.6.14
8. ✅ Tester chaque fonctionnalité

---

**Auteur** : Copilot  
**Version** : 1.6.14-planning
