# Plan de Correction - 7 Nouveaux Bugs

## Bug 1: Daily Expense Reset with Date Grouping
**File**: gestionnaire.dart
**Current**: Affiche toutes les dépenses du jour sans groupage
**Fix**: 
- Grouper les dépenses par date (new Date() chaque jour)
- Afficher ligne de séparation avec date et total pour chaque jour
- Utiliser structure temporelle pour reset automatique

## Bug 2: Show Supplier on Each Article
**File**: articles_stock.dart
**Current**: N'affiche pas le fournisseur dans subtitle
**Fix**: 
- Ajouter fournisseur dans query getArticles() -> fournisseur_id
- Mapper fournisseur_id à fournisseur.nom dans Donnees.produits
- Afficher "Fournisseur: Nom" dans subtitle

## Bug 3: TOPS - Last Month (30 days)
**File**: statistiques.dart (ligne ~186-200)
**Current**: Calcule sur ventesProduitsDuJour (seulement aujourd'hui)
**Fix**: 
- Changer pour utiliser les 30 derniers jours
- Filter Donnees.ventesJour avec DateTime.now().subtract(Duration(days: 30))
- Recalculer top 5 articles

## Bug 4: Default Description Format
**File**: statistiques.dart (historique mouvements)
**Current**: Affiche description brute
**Fix**:
- Garder description par défaut template
- Si utilisateur ajoute description, insérer au milieu:
  "Description par défaut... [description user] ... date"

## Bug 5: Return Photos Section UI
**File**: commandes_vente.dart (retour dialog, ~2930)
**Current**: 
- Bouton caméra avec icon camera_alt_outlined
- Affiche "Prendre une photo"
**Fix**:
- Retirer video icon (ne pas l'ajouter)
- Changer bouton pour "Importer photos" (file picker)
- Créer galerie séparée avec label "Photos de retour"
- Garder photo original séparée

## Bug 6: RLS Error on Return Submit
**File**: demander_retour_commande_vente function
**Current**: StorageException - new row violates RLS policy
**Fix**: 
- Créer migration avec permissive RLS policies
- Or: modifier fonction pour bypass RLS
- Migration: 20261206101000_fix_return_rls_policy.sql

## Bug 7: Purchase Price Currency in New Order
**File**: ventes_directes.dart or nouvelle_commande.dart
**Current**: Prix achat affiche juste le montant sans devise
**Fix**:
- Récupérer devise du fournisseur via articles.devise_prix_achat
- Afficher "12600 FCFA" ou "45 USD" selon fournisseur
- Utiliser prix_achat.dart format existant
