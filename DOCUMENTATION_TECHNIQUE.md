# Documentation Technique - Application DIVINA-LLC

## Architecture Générale

### Frontend
- **Framework**: Flutter (iOS, Android, Web)
- **Version**: 1.6.13+161
- **State Management**: StatefulWidget avec Donnees static
- **UI Framework**: Material Design 3

### Backend
- **Platform**: Supabase (PostgreSQL + Realtime + Auth)
- **Project ID**: ufamochcgwxqwhbzetnz
- **Environment**: Production
- **Storage**: Supabase Storage (brouillons-vente, images, etc.)

### Base de Données Principale

#### Tables Critiques
1. **employes** - Gestion des utilisateurs
   - id, prenom, nom, email, role, date_entree, actif

2. **commandes_vente** - Ventes des clients
   - id, client_nom, client_telephone, adresse_livraison, total, statut, etc.

3. **tresorerie_comptes** - Soldes des comptes
   - type (ESPECE, MOMO), solde

4. **tresorerie_mouvements** - Historique des mouvements
   - type, montant, compte_source_type, compte_dest_type, description

5. **articles** (aliased as produits) - Inventaire
   - code, nom, prix_vente, prix_achat, quantite, categorie

6. **commandes_fournisseur** - Approvisionnement
   - id, numero, fournisseur_id, montant, statut

7. **ventes_jour** - Chiffre d'affaires journalier
   - Computed view sur commandes_vente

#### Rôles d'Utilisateurs
- **PROPRIETAIRE** - Propriétaire du magasin (accès complet)
- **GESTIONNAIRE** - Gère l'approvisionnement et les employes
- **VENDEUR** - Crée des ventes et gère le panier
- **LIVREUR** - Gère les livraisons

### Fonctionnalités Principales

#### Pour le Propriétaire
1. **Dashboard** - Vue d'ensemble des ventes, CA, objectifs
2. **Statistiques** - Rapports et analyses
3. **Gestion d'Employes** - Créer, modifier, supprimer employes
4. **Configuration** - Paramètres de l'application
5. **Trésorerie** - Suivi des soldes ESPECE/MOMO
6. **Ventes Directes** - Ventes sans client défini

#### Pour le Gestionnaire
1. **Approvisionnement** - Gérer demandes et bons de commande
2. **Notifications** - Notifications d'approvisionnement
3. **Reimpression Étiquettes** - Revalider et imprimer étiquettes

#### Pour le Vendeur
1. **Point de Vente** - Créer ventes avec panier
2. **Scan Produits** - Scanner ou recherche par photo
3. **Gestion Ventes** - Modifier brouillons avant validation
4. **Livreur** - Suivi de livraison

### Problèmes Corrigés (Session Actuelle)

#### SQL/Supabase
- ✓ Migrations cassées supprimées (20261205190000, 20261205195000)
- ✓ RLS policies fixées (utilise public.current_employe_role() au lieu de auth.users)
- ✓ Contraintes d'unicité ajoutées sur tresorerie
- ✓ Fonctions Postgres corrigées

#### Dart/Flutter
- ✓ Ajout de error handling sur Supabase RPC calls
- ✓ Remplacement de `.single()` calls par safe `.first`
- ✓ Ajout de try-catch sur opérations critiques
- ✓ Vérification mounted avant setState

### Schéma de Déploiement

#### Environment: Production (Supabase Linked)
- Database: PostgreSQL managé par Supabase
- Auth: Supabase Auth
- Storage: Supabase Storage
- Realtime: Supabase Realtime
- Edge Functions: Supabase Edge Functions

#### Branches Git
- **main** - Code stable en production (protégée)
- **bertrick-3** - Développement actif
- **bugfix/complete-audit-and-fixes** - Corrections actuelles

### Dépendances Critiques
- supabase_flutter: ^2.0.0
- flutter_dotenv: Configuration environnement
- pdf: Génération d'étiquettes
- mobile_scanner: Scanner code barre/QR
- intl: Localisation
- dio: Requêtes HTTP
- connectivity_plus: Vérification connexion
- shared_preferences: Stockage local

### Notes de Performance
- Build web: ~226 secondes
- Build APK: En cours (environ 300-400 secondes attendus)
- Taille APK attendue: 150-200 MB
- Taille Web: ~25-30 MB (avec tree-shaking)

### Accès Production
- **API URL**: https://ufamochcgwxqwhbzetnz.supabase.co
- **Auth**: Supabase JWT
- **Storage**: Supabase Storage buckets

### Próximas Fases Recommandées

1. **Phase 2**: Améliorer error handling sur tous les RPC calls
2. **Phase 3**: Mettre à jour Flutter 3.47.0+ (Material.dart deprecation)
3. **Phase 4**: Ajouter tests automatisés
4. **Phase 5**: Performance optimization (pagination, caching)
