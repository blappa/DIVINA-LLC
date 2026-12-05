# PLAN DE CORRECTIONS PRIORITAIRES

## PRIORITÉ 1: FIXES CRITIQUES SQL (Affectent l'app immédiatement)

### 1.1 Supprimer la migration 20261205190000_supprimer_commande_vente.sql
**Problème:** 
- Vérifie role dans auth.users (table incorrecte)
- Supprime des lignes avec mauvaise colonne (lignes_commande_vente vs commandes_vente_lignes)
**Solution:** Supprimer ce fichier - la cascade delete suffit

### 1.2 Fixer migration 20261205140000_tresorerie_comptes_et_mouvements.sql
**Problèmes:**
- Pas de unique constraint sur tresorerie_comptes.type
- reference_vente_id pas unique
**Solutions:**
- Ajouter: `ALTER TABLE tresorerie_comptes ADD UNIQUE(type);`
- Ajouter: `ALTER TABLE tresorerie_mouvements ADD UNIQUE(reference_vente_id);`

### 1.3 Fixer migration 20261205198000_fix_tresorerie_functions_final.sql
**Problèmes:**
- Role checks utilisent `!=` au lieu de `IS DISTINCT FROM`
- Backfill utilise `auth.users WHERE role = 'authenticated'` (n'existe pas)
- `created_at` type mismatch possible (timestamp vs timestamptz)
**Solutions:**
- Utiliser: `IS DISTINCT FROM 'PROPRIETAIRE'`
- Utiliser uuid valide pour cree_par en backfill
- Confirmer types timestamp

### 1.4 Supprimer migration 20261205195000_fix_tresorerie_role_check.sql
**Problème:** Version intermédiaire avec mêmes bugs que 20261205198000
**Solution:** Supprimer (supersédée par migration 20261205198000)

---

## PRIORITÉ 2: FIXES FLUTTER (Affectent fonctionnalités)

### 2.1 supabase_service.dart
- Ajouter null checks après .single() calls
- Ajouter try/catch sur tous les RPC calls
- Fixer type casts: int? → num? pour total
- Fixer la boucle unbounded dans supprimerBrouillonVente

### 2.2 statistiques.dart
- Ajouter mounted check avant setState
- Fixer type casts pour total/qte (double → int)
- Ajouter error state pour FutureBuilder

### 2.3 configuration_page.dart
- Ajouter transaction-like behavior pour configuration saves
- Mieux gérer les validations d'entrée

### 2.4 proprietaire.dart
- Fixer derniereSynchro (ne pas hardcoder)

### 2.5 Tous les fichiers
- Ajouter mounted checks
- Ajouter timeout sur Supabase calls
- Meilleure gestion des erreurs

---

## PRIORITÉ 3: FONCTIONNALITÉS (Nice to have)

### 3.1 Navigation
- Fixer routing "Simuler l'objection"
- Vérifier tous les routes

### 3.2 Configuration
- Vérifier que données existantes s'affichent

### 3.3 Calendrier
- Vérifier affichage correct

---

## ORDRE DE CORRECTIONS:

1. ✅ Supprimer migrations cassées
2. ✅ Fixer migrations SQL
3. ✅ Fixer Flutter code
4. ✅ Tester
5. ✅ Générer APK
6. ✅ Déployer web

---

## STATUS:

- [ ] Supprimer 20261205190000
- [ ] Supprimer 20261205195000
- [ ] Fixer 20261205140000
- [ ] Fixer 20261205198000
- [ ] Fixer supabase_service.dart
- [ ] Fixer statistiques.dart
- [ ] Fixer configuration_page.dart
- [ ] Tester localement
- [ ] APK finale
- [ ] Web deploy

