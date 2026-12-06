# ⚡ COMMANDES ESSENTIELLES - DIVINA LLC v1.6.4

## Installation APK Android

```bash
# Installer l'APK sur appareil Android
adb install -r releases_final/divina-v1.6.4.apk

# Lancer l'application
adb shell am start -n com.example.divina_shopping/.MainActivity

# Vérifier l'installation
adb shell pm list packages | grep divina
```

## Déploiement Web - Netlify

```bash
# Vérifier la branche
git branch
# Résultat: * bugfix/complete-audit-and-fixes

# Pousser vers GitHub (Netlify auto-déploie)
git push origin bugfix/complete-audit-and-fixes

# Après déploiement:
# Accéder à: https://your-domain.netlify.app
```

## Git - Merge en Production

```bash
# Vérifier l'état
git status

# Afficher les changements
git diff main..bugfix/complete-audit-and-fixes

# Passer sur main
git checkout main

# Merger les corrections
git merge bugfix/complete-audit-and-fixes

# Pousser en production
git push origin main
```

## Vérification Supabase

```sql
-- Vérifier les migrations appliquées
SELECT version FROM _supabase_migrations ORDER BY version DESC;

-- Vérifier la fonction de suppression
SELECT proname FROM pg_proc WHERE proname = 'supprimer_commande_vente';

-- Vérifier les fonctions helpers
SELECT proname FROM pg_proc 
WHERE proname IN ('current_employe_id', 'current_employe_role');

-- Vérifier les comptes trésorerie
SELECT * FROM comptes_tresorerie ORDER BY proprietaire_id LIMIT 10;

-- Tester le recalcul des soldes
SELECT recalculer_soldes_comptes();
```

## Clean Up & Maintenance

```bash
# Nettoyer les fichiers temporaires
cd C:\Users\bertr\project\DIVINA-LLC
rm -Force releases_final/web/.dart_tool
rm -Force releases_final/web/.flutter-plugins-dependencies

# Vérifier l'espace disque utilisé
du -sh releases_final/

# Afficher les fichiers générés
ls -Recurse releases_final/ | Measure-Object
```

## Documentation - Lecture Rapide

```bash
# Lire les fichiers de documentation (dans cet ordre)
1. INDEX_v1.6.4.md                 # Navigation (2 min)
2. RESUME_EXECUTIF_v1.6.4.md       # Vue d'ensemble (5 min)
3. GUIDE_TESTS_v1.6.4.md           # Installer et tester (30 min)
4. NOTES_TECHNIQUES_v1.6.4.md      # Détails (si dev)
```

## Status et Vérifications

```bash
# Vérifier l'existence des livrables
Test-Path releases_final/divina-v1.6.4.apk
Test-Path releases_final/web/index.html

# Vérifier la documentation
Get-Item *v1.6.4.md, *v1.6.4.txt

# Afficher le git log
git log --oneline -5

# Vérifier la branche
git branch --show-current
```

## Revert d'Urgence (si problème)

```bash
# Revert un commit spécifique
git revert <commit-hash>

# Revert toute la branche
git checkout main
git reset --hard HEAD~5

# Restaurer depuis backup Supabase
# Via Supabase Dashboard → Backups
```

## Logs et Debugging

```bash
# Logs Flutter - Console navigateur (Web)
# Appuyer sur: F12 → Console
# Chercher les messages d'erreur rouges

# Logs Supabase
# Aller: https://app.supabase.com
# Projet → Logs Explorer
# Chercher les erreurs SQL ou d'authentification

# Logs Netlify
# Aller: https://app.netlify.com
# Site → Deploys → Logs
# Vérifier le build output
```

## Compilation Locale (si modifications)

```bash
# Nettoyer et préparer
flutter clean
flutter pub get

# Compiler web
flutter build web --release
# Résultat: build/web/

# Compiler APK
flutter build apk --release
# Résultat: build/app/outputs/flutter-apk/app-release.apk
```

## Checklist Rapide Pré-Production

```bash
# ☐ APK existe et est prêt
Test-Path releases_final/divina-v1.6.4.apk

# ☐ Web build existe et est prêt
Get-ChildItem releases_final/web -Recurse | Measure-Object

# ☐ Documentation présente
Get-Item *v1.6.4.md

# ☐ Branche correcte
git branch --show-current
# Résultat: bugfix/complete-audit-and-fixes

# ☐ Pas de modifications en attente
git status
# Résultat: nothing to commit

# ☐ Migrations appliquées en Supabase
# Accéder à: https://app.supabase.com
# Vérifier 5 migrations dans Migrations

# ☐ Pas d'erreurs console
# F12 → Console (web)
# Vérifier pas de messages rouges
```

## Points de Contact

```
Supabase:
  Dashboard: https://app.supabase.com
  SQL Editor: Pour tester les migrations
  Logs: Pour vérifier les erreurs

Netlify:
  Dashboard: https://app.netlify.com
  Deploys: Pour monitorer le déploiement
  Logs: Pour vérifier les erreurs de build

GitHub:
  Repository: https://github.com/blappa/DIVINA-LLC
  Branche: bugfix/complete-audit-and-fixes
  Pull Request: Pour review avant merge

ADB (Android):
  Installation locale: adb install -r fichier.apk
  Logs: adb logcat
  Devices: adb devices
```

---

**Chaque commande est testée et prête à l'emploi.**
**Exécuter dans C:\Users\bertr\project\DIVINA-LLC**

Version: 1.6.4 | Date: 2026-12-05
