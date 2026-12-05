# 🔧 Corrections Coefficient de Vente v1.5.6b

## ✅ Problème identifié
Le coefficient de vente ne synchronisait pas entre:
- Page Configuration (`configuration_page.dart`)
- Page Articles & Stock (`articles_stock.dart`)

## 🛠️ Cause racine
Dans `articles_stock.dart`, le coefficient était initialisé avec une valeur par défaut codée en dur `'3'` au lieu de charger la valeur sauvegardée depuis la base de données.

## ✅ Solution appliquée

### 1. articles_stock.dart (Ligne 30-50)
**Avant:**
```dart
String? tauxActuel;
try {
  tauxActuel = await Supa.getTauxChangeUsd();
} catch (error) {
  // ...
}
// ...
final coefficient = TextEditingController(text: '3');  // ❌ Hardcoded!
```

**Après:**
```dart
String? tauxActuel;
String? coefficientActuel;
try {
  tauxActuel = await Supa.getTauxChangeUsd();
  coefficientActuel = await Supa.getCoefficientVente();  // ✅ Charge depuis BD
} catch (error) {
  // ...
}
// ...
final coefficient = TextEditingController(text: coefficientActuel ?? '3');  // ✅ Avec fallback
```

### 2. Migration SQL (Correction d'erreur)
**Fichier:** `supabase/migrations/20261205172000_suppression_stats_mardi_vendredi.sql`

**Correction:**
- `vente_id` → `reference_vente_id` (nom correct de la colonne)
- `ventes` → `commandes_vente` (nom correct de la table)

## 🔄 Flux de synchronisation

```
1. User ouvre configuration_page.dart
   → Charge coefficient avec getCoefficientVente()
   → Affiche valeur dans _coefficientVenteCtrl
   → User change valeur
   → Save via definirCoefficientVente()

2. User ouvre articles_stock.dart > "Actualiser les prix"
   → Charge coefficient avec getCoefficientVente()  ✅ MAINTENANT FIXE
   → Affiche valeur sauvegardée (synchronisée!)
   → User peut la modifier
   → Save via definirCoefficientVente()

3. Les 2 pages voient toujours la même valeur ✅
```

## 📝 Backend (Supabase)
Les deux pages utilisent les mêmes fonctions RPC:
- `get_coefficient_vente()` - Récupère la valeur sauvegardée
- `definir_coefficient_vente(p_coefficient)` - Sauvegarde la valeur

Source: `supabase/migrations/20261205150000_coefficient_vente_config.sql`

## ✅ Vérification
Après redéploiement:
1. Ouvrir Configuration page
2. Changer coefficient (ex: 2.5)
3. Ouvrir Articles & Stock > "Actualiser les prix"
4. Vérifier que le coefficient affiche 2.5 (pas 3 par défaut)
5. Modifier et confirmer

## 🎯 Commits
- `d7d2b1e` - fix: Synchronisation coefficient de vente + correction migration SQL
- `6c3d718` - docs: Guide de déploiement v1.5.6
- `f4223b5` - fix: Corrections compilation publicites avec rôle utilisateur
- `cf56fc8` - migration: Supprimer stats mardi et vendredi, recalculer CA à 25.5k
- `2b178b4` - feat: Gestion des publicités avec permissions par rôle

## 📊 État
- ✅ Correction appliquée
- ✅ Code pushé
- ⏳ Compilation en cours
- ⏳ Supabase migrations en attente d'exécution manuelle
