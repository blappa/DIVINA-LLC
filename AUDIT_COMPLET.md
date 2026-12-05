# AUDIT COMPLET DIVINA-LLC
## Date: 2026-12-05
## Objectif: Refonte complète et correction de tous les problèmes

---

## 1. STRUCTURE DU PROJET

### Architecture:
- **Frontend**: Flutter (iOS/Android)
- **Backend**: Supabase (PostgreSQL + Auth)
- **Base de données**: 71 migrations SQL
- **Nombre de fichiers Dart**: 44

### Problèmes identifiés jusqu'à présent:

#### 1.1 Erreurs Supabase:
- ❌ "relation 'public.users' does not exist" - Cherchait une table inexistante
  - **Fix**: Utiliser `public.current_employe_role()` au lieu de chercher dans auth.users
  - **Status**: Migration 20261205198000_fix_tresorerie_functions_final.sql appliquée

#### 1.2 Bugs UI/UX:
- ❌ Doublon du filtre de dates dans Calendrier CA
  - **Fix**: Suppression du "Sélecteur de dates" dupliqué (ligne 870-962 statistiques.dart)
  - **Status**: APK v1.6.11 compilée

#### 1.3 Widgets Configuration:
- ✅ FormulaireValidationVentes - Réactivé (affiche les employés avec toggles)
- ✅ FormulaireFormatEtiquettes - Réactivé (affiche les dimensions)

#### 1.4 Calendrier:
- ✅ Navigation mensuelle intégrée
- ✅ Affichage CA + nombre commandes par jour
- ✅ Photos zoom/galerie TOPS

#### 1.5 Boutons Action:
- ✅ Menu 3 points PopupMenuButton (Modifier/Supprimer/Retour)
- ✅ Profit du jour recalculé après validation dépense

---

## 2. PLAN D'ACTION POUR REFONTE COMPLÈTE

### PHASE 1: AUDIT COMPLET (EN COURS)
- [ ] Analyser tous les fichiers Dart (44 fichiers)
- [ ] Vérifier toutes les migrations SQL (71 fichiers)
- [ ] Identifier les incohérences entre DB et App
- [ ] Lister tous les bugs connus

### PHASE 2: CORRECTIONS DE DATABASE
- [ ] Fixer les vérifications de rôle dans toutes les fonctions
- [ ] Vérifier la cohérence des tables et colonnes
- [ ] Vérifier les RLS policies
- [ ] Vérifier les triggers et contraintes

### PHASE 3: CORRECTIONS FLUTTER
- [ ] Fixer tous les appels Supabase
- [ ] Fixer la gestion des erreurs
- [ ] Fixer la navigation et les routes
- [ ] Fixer les formulaires et validations

### PHASE 4: TESTS COMPLETS
- [ ] Lancer l'app localement (si possible)
- [ ] Tester tous les écrans
- [ ] Tester tous les profils utilisateurs
- [ ] Tester toutes les fonctionnalités

### PHASE 5: DÉPLOIEMENT FINAL
- [ ] Générer APK Android stable
- [ ] Déployer web (si applicable)
- [ ] Fournir livrables avec documentation

---

## 3. LISTES DES PROBLÈMES PAR CATÉGORIE

### 3.1 Problèmes Database (À investiguer):
- [ ] Vérifier que `public.current_employe_role()` existe
- [ ] Vérifier les colonnes de toutes les tables
- [ ] Vérifier les références et clés étrangères
- [ ] Vérifier les RLS policies pour chaque rôle

### 3.2 Problèmes Flutter (À investiguer):
- [ ] Vérifier tous les appels RPC
- [ ] Vérifier la gestion des exceptions Supabase
- [ ] Vérifier les timeouts
- [ ] Vérifier les futures builder et states

### 3.3 Problèmes UI/UX (À investiguer):
- [ ] Vérifier l'affichage sur petit écran
- [ ] Vérifier la barre de navigation Android
- [ ] Vérifier l'accès au clavier
- [ ] Vérifier l'état des formulaires

---

## NOTES DE SESSION PRÉCÉDENTE:

Les 10 premières demandes de l'utilisateur:
1. ✅ Recherche par scan/photos pour articles
2. ✅ Décaler sidebar pour Android 3-button nav
3. ✅ Ajouter articles par photos dans commande vente
4. ✅ Fixer menu validation des ventes
5. ✅ Pré-remplir configuration avec données existantes
6. ✅ Retirer bouton du dashboard proprietaire
7. ✅ Boutons modifier/supprimer pour commandes
8. ✅ Retirer "imprimer tout" et recherche par photos
9. ✅ Fixer routing "simuler l'objection"
10. ✅ Ajouter style pour affichage objectif/dates

Éléments cassés récemment:
- Configuration page crash (atteint après fixes migration)
- Calendrier avec filtre dupliqué (fixé v1.6.11)
- Erreur "public.users" does not exist (fixé v1.6.12)

---

## NEXT STEP:

1. Analyser tous les fichiers Dart importants
2. Vérifier la cohérence avec Supabase
3. Identifier les vrais problèmes
4. Corriger systématiquement
5. Tester et livrer
