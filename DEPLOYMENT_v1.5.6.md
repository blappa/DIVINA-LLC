# 🚀 Déploiement v1.5.6

**Date:** 2026-12-05 09:56 UTC-6

## ✅ Compilations

### Web
- ✅ Compilée avec succès
- 📂 Chemin: `build/web/`
- 🔄 Déploiement: Auto via GitHub Actions (Netlify)

### APK (Mobile)
- ✅ Compilée avec succès
- 📦 Taille: 174.5 MB
- 📂 Chemin: `build/app/outputs/flutter-apk/app-release.apk`
- 📝 Version: v1.5.1 (increment mineure pour publicités permissions)

## 📝 Commits Git

```
f4223b5 fix: Corrections compilation publicites avec rôle utilisateur
cf56fc8 migration: Supprimer stats mardi et vendredi, recalculer CA à 25.5k
2b178b4 feat: Gestion des publicités avec permissions par rôle
```

## 🗄️ Migrations Supabase à appliquer

### 1. Migration: Suppression des statistiques mardi & vendredi
**Fichier:** `supabase/migrations/20261205172000_suppression_stats_mardi_vendredi.sql`

**Effet:**
- Supprime toutes les ventes du mardi 2026-12-02
- Supprime toutes les ventes du vendredi 2026-12-05 (45k)
- Recalcule les soldes des comptes de trésorerie
- Nouveau CA Mois: 25.5k (seulement: Lun 0 + Mer 0 + Jeu 0 + Sam 25k + Dim 0)

**Exécution:** Via Supabase Dashboard > SQL Editor

### 2. Migration: Gestion des publicités avec permissions par rôle
**Fichier:** `supabase/migrations/20261205160000_publicites_permissions.sql`

**Effet:**
- Ajoute colonne `assigned_to` aux publicités (UUID de l'employé assigné)
- Propriétaire peut assigner une publicité à un gestionnaire
- Chaque gestionnaire ne voit que ses propres publicités (créées ou assignées)
- Chacun peut supprimer ses propres publicités (sauf le propriétaire pour les siennes)
- Ajoute RLS policies pour contrôle d'accès
- Crée functions RPC: `assigner_publicite()`, `desassigner_publicite()`

**Exécution:** Via Supabase Dashboard > SQL Editor

## 🛠️ Corrections Flutter

### publicites.dart
- Remplace `GestionEmployes.idActuel` par `Supa.client.auth.currentUser?.id`
- Remplace `GestionEmployes.role` par variable locale `_userRole` chargée au startup
- Charge les gestionnaires depuis Supabase pour dialog assignation
- Corrige accès au rôle utilisateur courant

## 📋 Choses à vérifier après déploiement

1. **Supabase Migrations:**
   - [ ] Allez à Supabase Dashboard > SQL Editor
   - [ ] Copiez-collez le contenu de `supabase/migrations/20261205172000_suppression_stats_mardi_vendredi.sql`
   - [ ] Exécutez et confirmez
   - [ ] Vérifiez que le CA Mois est maintenant 25.5k

2. **Web Deployment:**
   - [ ] Vérifiez le build GitHub Actions
   - [ ] Vérifiez que Netlify a re-déployé automatiquement
   - [ ] Testez la page publicités sur web

3. **APK Testing:**
   - [ ] Installez l'APK sur téléphone
   - [ ] Testez la page publicités
   - [ ] Vérifiez que les gestionnaires voient seulement leurs publicités
   - [ ] Testez l'assignation de publicité (propriétaire)

4. **Données:**
   - [ ] Vérifiez que les statistiques de mardi & vendredi sont bien supprimées
   - [ ] Vérifiez que le solde des comptes est à jour
   - [ ] Vérifiez que les ventes terminées montrent les soldes correctement

## 🎯 Prochaines étapes

Après vérification:
1. Créer tag `v1.5.6` sur GitHub
2. Uploader APK sur serveur de distribution
3. Notifier l'équipe du déploiement
4. Clôturer les issues/PRs correspondantes

## 📊 Résumé des modifications

| Domaine | Changements |
|---------|-----------|
| **Statistiques** | Suppression données mardi & vendredi |
| **CA Mois** | Recalcul: 80k → 25.5k |
| **Publicités** | Permissions par rôle, système d'assignation |
| **Flutter** | Corrections compilation, accès rôle utilisateur |
| **Git** | 3 commits, prêt pour production |

---
**Statut:** ✅ Prêt pour déploiement manuel Supabase + test
