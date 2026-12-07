# Fonctionnalité: Affichage des commandes associées à chaque publicité

**Date**: 6 Décembre 2026  
**Statut**: Implémentée (en attente de déploiement)

---

## 📋 Résumé

Chaque publicité dans l'historique affiche maintenant les commandes ventes qui lui sont associées, avec la possibilité de les déplier/replier pour voir les détails.

## 🎯 Objectif

- Améliorer la traçabilité entre publicités et commandes
- Afficher rapidement quelles commandes ont été créées depuis une publicité
- Faciliter le suivi des ventes par publicité

## 🛠️ Implémentation

### 1. Base de données (Supabase)

**Migration créée**: `20261206210000_add_publicite_id_to_brouillons_and_commandes.sql`

**Modifications**:
- ✅ Ajout colonne `publicite_id` à table `brouillons_vente`
- ✅ Ajout colonne `publicite_id` à table `commandes_vente`
- ✅ Index créé sur `brouillons_vente(publicite_id)`
- ✅ Index créé sur `commandes_vente(publicite_id)`
- ✅ Fonction SQL `get_commandes_vente_by_publicite()` créée
- ✅ Fonction SQL `count_commandes_vente_by_publicite()` créée

### 2. Code Dart

#### Fichier: `lib/supabase_service.dart`

Deux nouvelles méthodes ajoutées:

```dart
// Récupère les commandes associées à une publicité (avec pagination)
static Future<List<Map<String, dynamic>>> getCommandesVenteByPublicite(
  String publiciteId, {
  int limit = 10,
  int offset = 0,
})

// Compte le total des commandes associées à une publicité
static Future<int> countCommandesVenteByPublicite(String publiciteId)
```

#### Fichier: `lib/commandes_vente.dart`

- ✅ Ajout paramètre `publiciteId` à classe `NouvelleCommandeVentePage`
- ✅ Stockage du `publiciteId` dans le brouillon lors de la sauvegarde

```dart
// Dans _sauvegarderBrouillon():
donnees: {
  ...
  'publicite_id': widget.publiciteId,
  ...
}
```

#### Fichier: `lib/publicites.dart`

- ✅ Ajout du widget `_PubliciteHistoriqueCard` (StatefulWidget)
- ✅ Menu expandable pour chaque publicité
- ✅ Affichage des 5 dernières commandes
- ✅ Indicateur si plus de 5 commandes
- ✅ Codes couleur par statut (EN_ATTENTE, LIVREE, ANNULEE, NON_LIVREE)

### 3. UI/UX

**Affichage par publicité**:
```
┌─────────────────────────────────────────────────┐
│ 📢 Publicité Name                        [icons] │
│ Créée par User · 10 articles                     │
│ Exportée le 05/12/2026                          │
│ 📌 Assignée à vous                              │
├─────────────────────────────────────────────────┤
│ ▼ Commandes associées         (expandable)      │
│                                                   │
│ ┌─────────────────────────────────────────────┐ │
│ │ REF-2026-001        1,500 F                 │ │
│ │ Client: John Doe    [EN_ATTENTE]            │ │
│ │ 05/12/2026                                  │ │
│ └─────────────────────────────────────────────┘ │
│                                                   │
│ ┌─────────────────────────────────────────────┐ │
│ │ REF-2026-002        2,000 F                 │ │
│ │ Client: Jane Smith  [LIVREE]                │ │
│ │ 04/12/2026                                  │ │
│ └─────────────────────────────────────────────┘ │
│                                                   │
│ +3 autres commandes                             │
└─────────────────────────────────────────────────┘
```

**Champs affichés par commande**:
- Référence (gras)
- Nom du client
- Date (format: Aujourd'hui / Hier / JJ/MM/YYYY)
- Montant total (en rouge)
- Statut (badge coloré)

**Codes couleur des statuts**:
- 🟠 EN_ATTENTE → Orange
- 🟢 LIVREE → Vert
- 🔴 ANNULEE → Rouge
- 🟡 NON_LIVREE → Ambre
- ⚫ Autre → Gris

## 📊 Données techniquement

### Flux de données

1. **Création commande**:
   ```
   Publicité → _PageBonCommande → NouvelleCommandeVentePage
                                        ↓
                           widget.publiciteId passé
                                        ↓
                        Brouillon sauvegardé avec publicite_id
                                        ↓
                        Commande créée avec publicite_id
   ```

2. **Affichage dans historique**:
   ```
   PublicitesPage chargement
            ↓
   For each publicité
            ↓
   _PubliciteHistoriqueCard
            ↓
   User click expand
            ↓
   getCommandesVenteByPublicite(publiciteId)
            ↓
   RPC call → get_commandes_vente_by_publicite()
            ↓
   Affichage 5 premiers résultats + comptage total
   ```

## 🧪 Tests à effectuer

### Test 1: Création depuis publicité
- [ ] Ouvrir historique des publicités
- [ ] Cliquer sur "Bon de commande" pour une publicité
- [ ] Remplir le formulaire et créer une commande
- [ ] Vérifier que `publicite_id` est stocké dans le brouillon

### Test 2: Affichage des commandes
- [ ] Ouvrir historique des publicités
- [ ] Cliquer sur expand pour une publicité
- [ ] Vérifier que les commandes associées s'affichent
- [ ] Vérifier que l'indicateur "+N autres" s'affiche si > 5 commandes

### Test 3: Rafraîchissement
- [ ] Créer une nouvelle commande depuis une publicité
- [ ] Vérifier qu'elle apparaît dans la liste (après expand)

### Test 4: Statuts
- [ ] Vérifier les couleurs des badges de statut
- [ ] Vérifier que les dates s'affichent correctement

### Test 5: Pagination
- [ ] Vérifier que maximum 5 commandes s'affichent par défaut
- [ ] Vérifier que le comptage total est correct

## 🚀 Déploiement

**Étapes**:
1. Appliquer la migration SQL: `20261206210000_add_publicite_id_to_brouillons_and_commandes.sql`
2. Redémarrer Supabase pour activer les fonctions RPC
3. Compiler et déployer le nouvel APK
4. Tester sur device réel

## 📝 Notes

- Le `publicite_id` peut être `NULL` pour les brouillons/commandes créés manuellement (pas depuis une publicité)
- Les commandes avec `publicite_id = NULL` ne s'affichent pas dans la section "Commandes associées"
- La limite par défaut est 5 commandes (configurable via paramètre `limit`)
- Le chargement des commandes ne se fait que si l'utilisateur clique sur "Commandes associées"

## 🔄 Modifications futures possibles

- Ajout d'un bouton "Voir toutes les commandes" pour paginer
- Affichage des détails des articles de chaque commande
- Tri/filtrage des commandes par statut, date, montant
- Statistiques par publicité (nombre total de commandes, chiffre d'affaires, etc.)

---

**Statut**: ✅ Développement terminé, en attente des tests en production
