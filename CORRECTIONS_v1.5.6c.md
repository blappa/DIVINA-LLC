# 📊 Résumé des corrections v1.5.6c

## ✅ Problèmes corrigés

### 1. **Coefficient de vente - Désynchronisation**
**Pages affectées:** Configuration + Articles & Stock

**Problème:**
- Page Configuration chargeait le coefficient sauvegardé ✅
- Page Articles & Stock l'initialisait toujours à '3' ❌
- Pas de synchronisation entre les deux pages

**Correction:**
- Charge le coefficient dans `actualiserPrixArticles()` via `getCoefficientVente()`
- Affiche la valeur sauvegardée au lieu de la valeur par défaut
- Les deux pages utilisent maintenant la même source de vérité (Supabase)

**Fichier:** `lib/articles_stock.dart` (Lignes 30-50)

---

### 2. **Migration SQL - Noms de colonnes/tables incorrects**
**Fichier:** `supabase/migrations/20261205172000_suppression_stats_mardi_vendredi.sql`

**Erreur SQL:**
```
ERROR: 42703: column "vente_id" does not exist
LINE 20: where vente_id not in (select id from ventes);
```

**Corrections:**
- `vente_id` → `reference_vente_id` (nom correct de la colonne)
- `ventes` → `commandes_vente` (nom correct de la table)
- Suppression des orphelins de trésorerie corrigée

---

### 3. **Migration RLS - Policies déjà existantes**
**Fichier:** `supabase/migrations/20261205160000_publicites_permissions.sql`

**Erreur SQL:**
```
ERROR: 42710: policy "publicites_proprietaire_view" for table "publicites" already exists
```

**Cause:**
- Création de policies sans vérifier leur existence
- Réexécution de la migration causait erreur 42710

**Correction:**
- Ajoute `drop policy if exists` pour toutes les policies avant création
- Permet réexécution sûre de la migration
- Toutes les policies existantes maintenant droppées en début

**Policies droppées:**
```
publicites_gestion
publicite_articles_gestion
publicites_proprietaire_view
publicites_gestionnaire_view
publicites_proprietaire_create
publicites_gestionnaire_create
publicites_proprietaire_update
publicites_gestionnaire_update
publicites_proprietaire_delete
publicites_gestionnaire_delete
publicite_articles_proprietaire_view
publicite_articles_gestionnaire_view
publicite_articles_proprietaire_write
publicite_articles_gestionnaire_write
```

---

## 📝 Commits effectués

```
d1dc34e fix: Corrections migrations Supabase - drop policies existantes
d7d2b1e fix: Synchronisation coefficient de vente + correction migration SQL
6c3d718 docs: Guide de déploiement v1.5.6
f4223b5 fix: Corrections compilation publicites avec rôle utilisateur
cf56fc8 migration: Supprimer stats mardi et vendredi, recalculer CA à 25.5k
2b178b4 feat: Gestion des publicités avec permissions par rôle
```

---

## 🎯 Prochaines étapes pour le déploiement

### 1. **Supabase Migrations** (Via SQL Editor)

Exécuter dans cet ordre:

#### A. Suppression stats mardi & vendredi
**Fichier:** `supabase/migrations/20261205172000_suppression_stats_mardi_vendredi.sql`

**Effet:**
- Supprime ventes du 2026-12-02 (10k) et 2026-12-05 (45k)
- Recalcule soldes de trésorerie
- Nouveau CA Mois: **25.5k**

#### B. Publicités permissions
**Fichier:** `supabase/migrations/20261205160000_publicites_permissions.sql`

**Effet:**
- Ajoute colonne `assigned_to` aux publicités
- Crée RLS policies pour gestion par rôle
- Crée functions RPC pour assignation

### 2. **Flutter Builds**

- ✅ Web: `build/web/` (auto-déploie via GitHub Actions → Netlify)
- ✅ APK: `build/app/outputs/flutter-apk/app-release.apk` (174.5 MB)

### 3. **Testing**

- [ ] Tester page Configuration: modifier coefficient
- [ ] Tester Articles & Stock: vérifier que coefficient est chargé correctement
- [ ] Tester Publicités: vérifier assignation par rôle
- [ ] Vérifier CA Mois = 25.5k

---

## 📊 État final

| Élément | Statut |
|---------|--------|
| Code Flutter | ✅ Corrigé |
| Migrations SQL | ✅ Corrigées |
| Git push | ✅ Fait |
| Compilations | ✅ Réussies |
| **Déploiement Supabase** | ⏳ Manuel requis |

---

## 🔗 Pour questions ou issues

- Vérifier les fichiers `.sql` pour syntaxe correcte
- Vérifier les RLS policies dans Supabase Dashboard
- Tester chaque migration individuellement en SQL Editor
