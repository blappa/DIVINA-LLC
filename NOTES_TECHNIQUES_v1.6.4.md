# 🔧 NOTES TECHNIQUES - DIVINA LLC v1.6.4

## Architecture et Modifications

### 1. Corrections de Code Flutter

#### lib/commandes_vente.dart (lignes 3135-3185)

**Changement**: Boutons Modifier et Supprimer
```dart
// AVANT:
onSelected: (value) {
  if (value == 'modifier') {
    Navigator.pop(context);  // ❌ Juste fermer le menu
  } else if (value == 'supprimer') {
    // ❌ Rien
  }
}

// APRÈS:
// Pour chaque PopupMenuItem:
onTap: () {
  Navigator.pop(context);
  if (action == 'modifier') {
    _modifierFraisLivraison();  // ✅ Appel réel
  } else if (action == 'supprimer') {
    _supprimerCommande();       // ✅ Appel réel avec RPC
  }
}
```

**Conditions d'affichage**:
```dart
// Afficher SEULEMENT si EN_ATTENTE
if (commande.statut == 'EN_ATTENTE') {
  // Afficher les boutons
}
```

#### lib/proprietaire.dart (lignes 1679-1708)

**Changement**: Menu Configuration
```dart
// AVANT:
PopupMenuButton(
  onSelected: (value) {
    // Global handler (ne marche pas toujours)
    _ouvrirConfiguration();
  }
)

// APRÈS:
PopupMenuItem(
  onTap: () {
    _ouvrirConfiguration();  // ✅ Appel direct sur chaque item
  }
)
```

---

### 2. Migrations Supabase

#### Migration 20261205207000: Supprimer Commande

```sql
CREATE OR REPLACE FUNCTION supprimer_commande_vente(id_commande UUID)
RETURNS JSON AS $$
DECLARE
  v_statut TEXT;
  v_employe_id UUID;
  v_cree_par UUID;
BEGIN
  -- Vérifier que l'utilisateur est authentifié
  IF auth.uid() IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Non authentifié');
  END IF;

  -- Récupérer la commande
  SELECT statut, employe_id, cree_par 
  INTO v_statut, v_employe_id, v_cree_par
  FROM commandes_vente
  WHERE id = id_commande;

  -- Vérifier que la commande existe
  IF v_statut IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Commande non trouvée');
  END IF;

  -- Vérifier que le statut est EN_ATTENTE
  IF v_statut != 'EN_ATTENTE' THEN
    RETURN json_build_object('success', false, 'error', 'Seules les commandes EN_ATTENTE peuvent être supprimées');
  END IF;

  -- Vérifier les permissions
  -- Propriétaire: peut supprimer ses propres commandes
  -- Gestionnaire: peut supprimer les commandes EN_ATTENTE du propriétaire
  IF current_employe_role() = 'proprietaire' THEN
    IF v_employe_id != auth.uid() THEN
      RETURN json_build_object('success', false, 'error', 'Permission refusée');
    END IF;
  ELSIF current_employe_role() = 'gestionnaire' THEN
    -- Le gestionnaire peut supprimer les commandes créées par le propriétaire
    -- Vérifier que c'est bien une commande du propriétaire
    IF (SELECT role FROM employes WHERE id = v_cree_par) != 'proprietaire' THEN
      RETURN json_build_object('success', false, 'error', 'Permission refusée');
    END IF;
  ELSE
    RETURN json_build_object('success', false, 'error', 'Seul le propriétaire et gestionnaire peuvent supprimer');
  END IF;

  -- Supprimer la commande
  DELETE FROM commandes_vente WHERE id = id_commande;

  RETURN json_build_object('success', true, 'message', 'Commande supprimée');
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
```

**Points clés**:
- Vérification du statut EN_ATTENTE
- Vérification des permissions par rôle
- Utilisation de `current_employe_role()` pour le rôle de l'utilisateur
- Retour JSON pour le frontend

#### Migration 20261205208000: Recalcul Soldes

**Problème initial**:
```sql
-- ❌ AVANT (colonnes inexistantes):
SELECT SUM(cv.montant_total)
FROM commandes_vente cv
WHERE cv.mode_paiement = 'ESPECES'      -- ❌ Colonne n'existe pas
AND cv.created_at >= ...                 -- ❌ Colonne n'existe pas
```

**Solution**:
```sql
-- ✅ APRÈS (colonnes correctes):
SELECT SUM(cv.montant_total)
FROM commandes_vente cv
WHERE cv.paiement = 'ESPECES'            -- ✅ Bon nom
AND cv.cree_le >= ...                    -- ✅ Bon nom
AND cv.statut = 'Livrée et confirmée'   -- ✅ Condition importante
```

**Noms de colonnes corrects**:
```
❌ INCORRECT          ✅ CORRECT
mode_paiement        → paiement
created_at           → cree_le
paiement_date        → cree_le
```

#### Migration 20261205209000: Fonctions Helpers

```sql
CREATE OR REPLACE FUNCTION current_employe_role()
RETURNS TEXT AS $$
BEGIN
  RETURN (
    SELECT role 
    FROM employes 
    WHERE id = auth.uid()
    LIMIT 1
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE OR REPLACE FUNCTION current_employe_id()
RETURNS UUID AS $$
BEGIN
  RETURN auth.uid();
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
```

**Utilisation dans les RPC**:
- `current_employe_role()` → Récupère le rôle de l'utilisateur
- `current_employe_id()` → Récupère l'UUID de l'utilisateur

#### Migration 20261205211000: Initialisation Trésorerie

```sql
-- Initialiser les comptes trésorerie pour chaque propriétaire
INSERT INTO comptes_tresorerie (proprietaire_id, type_paiement, solde)
SELECT DISTINCT e.id, paiement_type, 0
FROM employes e
CROSS JOIN (SELECT 'ESPECES' as paiement_type
            UNION SELECT 'MOMO'
            UNION SELECT 'ORANGE_MONEY') paiements
WHERE e.role = 'proprietaire'
  AND NOT EXISTS (
    SELECT 1 FROM comptes_tresorerie ct 
    WHERE ct.proprietaire_id = e.id 
    AND ct.type_paiement = paiements.paiement_type
  )
ON CONFLICT DO NOTHING;

-- Recalculer les soldes
SELECT recalculer_soldes_comptes();
```

---

## 3. Schema Supabase - Vérifications

### Tables Critiques

#### commandes_vente
```sql
-- Colonnes utilisées:
- id (UUID)
- statut (TEXT) → 'EN_ATTENTE', 'EN_LIVRAISON', 'Livrée et confirmée'
- paiement (TEXT) → NULL/'ESPECES'/'MOMO'/'ORANGE_MONEY'
- cree_le (TIMESTAMP)
- cree_par (UUID) → Référence employes.id
- employe_id (UUID) → Référence employes.id
- montant_total (NUMERIC)
```

#### employes
```sql
-- Colonnes utilisées:
- id (UUID) → PK, lié à auth.uid()
- role (TEXT) → 'proprietaire', 'gestionnaire', 'vendeur'
- nom (TEXT)
```

#### comptes_tresorerie
```sql
-- Colonnes utilisées:
- id (UUID)
- proprietaire_id (UUID) → Référence employes.id
- type_paiement (TEXT) → 'ESPECES', 'MOMO', 'ORANGE_MONEY'
- solde (NUMERIC)
```

### Politiques RLS (Row Level Security)

**Vérifier que les RLS sont correctes**:
```sql
-- Vérifier les politiques
SELECT * FROM pg_policies 
WHERE schemaname = 'public' 
AND tablename = 'commandes_vente';
```

---

## 4. Points Importants pour Maintenance

### Statuts de Commandes

⚠️ **Attention aux incohérences de format**:
```
Utilisés dans le code:
- 'EN_ATTENTE'              (majuscules + underscores)
- 'EN_LIVRAISON'           (majuscules + underscores)
- 'Livrée et confirmée'    (minuscules + espace)  ← INCOHÉRENT
```

**Recommendation**: Normaliser en 'LIVREE_CONFIRMEE' à l'avenir

### Noms de Colonnes

**Vérifier lors du développement**:
```
Existant:
  ✓ paiement       (pas mode_paiement)
  ✓ cree_le        (pas created_at)
  ✓ montant_total  (pas amount_total)
  ✓ cree_par       (pas created_by)
```

### Authentification et Auth UID

```dart
// Flutter - Récupérer l'auth UID:
final user = supabase.auth.currentUser;
final uid = user?.id;

// Supabase SQL - Accéder à l'auth UID:
SELECT auth.uid();  -- Retourne l'UUID de l'utilisateur
```

---

## 5. Tests de Vérification

### SQL pour vérifier les migrations

```sql
-- Vérifier les migrations appliquées
SELECT version FROM _supabase_migrations 
ORDER BY version DESC LIMIT 10;

-- Vérifier la fonction supprimer_commande_vente
SELECT proname FROM pg_proc WHERE proname = 'supprimer_commande_vente';

-- Vérifier les fonctions helpers
SELECT proname FROM pg_proc 
WHERE proname IN ('current_employe_id', 'current_employe_role');

-- Tester recalculer_soldes_comptes
SELECT recalculer_soldes_comptes();

-- Vérifier les comptes trésorerie
SELECT * FROM comptes_tresorerie ORDER BY proprietaire_id;
```

### Flutter pour vérifier les corrections

```dart
// Test de modification frais livraison
await supabase.rpc('modifier_frais_livraison', params: {
  'id_commande': commandeId,
  'nouveaux_frais': 50
});

// Test de suppression
await supabase.rpc('supprimer_commande_vente', params: {
  'id_commande': commandeId,
});

// Ouvrir Configuration
Navigator.push(context, MaterialPageRoute(builder: (_) => ConfigurationPage()));

// Vérifier les soldes
final comptes = await supabase
  .from('comptes_tresorerie')
  .select()
  .execute();
```

---

## 6. Dépannage Développeur

### Erreur: "colonne cv.created_at does not exist"
```
Cause: Utilisation du mauvais nom de colonne
Solution: Remplacer par 'cree_le'
Fichier: Migrations Supabase
```

### Erreur: "current_employe_role() does not exist"
```
Cause: Fonction helper non créée
Solution: Exécuter migration 20261205209000
Fichier: Supabase migrations
```

### Bouton Modifier ne fonctionne pas
```
Cause: Navigator.pop() sans appel de fonction
Solution: Ajouter _modifierFraisLivraison()
Fichier: lib/commandes_vente.dart ligne 3160
```

### Configuration ne s'ouvre pas
```
Cause: PopupMenuButton onSelected ne navigue pas correctement
Solution: Utiliser PopupMenuItem onTap
Fichier: lib/proprietaire.dart ligne 1700
```

---

## 7. Prochaines Améliorations Suggérées

### Court terme
1. Normaliser les statuts de commandes (EN_MAJUSCULE)
2. Ajouter des tests unitaires Flutter
3. Ajouter des tests de migration Supabase

### Moyen terme
1. Implémenter le logging des suppressions
2. Ajouter une piste d'audit complète
3. Mettre en cache les rôles utilisateur

### Long terme
1. Migrer vers une permission system plus robuste
2. Implémenter RBAC complet
3. Ajouter du versioning des données

---

## 8. Checklist de Code Review

```
Avant de merger en production:

Code Flutter:
  ☐ Pas de await() manquants
  ☐ Gestion des erreurs avec try-catch
  ☐ Null safety respectée
  ☐ Noms de variables cohérents

Migrations SQL:
  ☐ Noms de colonnes vérifiés
  ☐ Syntaxe PostgreSQL correcte
  ☐ Permissions RLS vérifiées
  ☐ Idempotence (safe à rejouer)

Tests:
  ☐ Boutons fonctionnent
  ☐ Configuration s'ouvre
  ☐ Soldes correctement calculés
  ☐ Pas de perte de données

Performance:
  ☐ Pas de N+1 queries
  ☐ Indexes utilisés
  ☐ Cache utilisé si applicable
```

---

## 9. Configuration du Déploiement

### Netlify (Web)
```toml
# netlify.toml
[build]
publish = "build/web"
command = "flutter build web"
```

### Version Android
```
minSdkVersion: 21
targetSdkVersion: 34
```

---

**Version**: 1.6.4  
**Date**: 2026-12-05  
**Branche**: bugfix/complete-audit-and-fixes

---

## Contacts Techniques

Pour questions sur:
- **Code Flutter**: Consulter lib/commandes_vente.dart et lib/proprietaire.dart
- **Supabase**: Consulter supabase/migrations/20261205*
- **Deployment**: Consulter netlify.toml
- **Tests**: Consulter GUIDE_TESTS_v1.6.4.md
