# Plan de Déploiement Web - Application DIVINA-LLC

## Statut Actuel
- **Build Web**: ✓ SUCCÈS
- **Build APK**: ⏳ EN COURS
- **Supabase**: ✓ Migrations appliquées
- **Git**: ✓ Commits effectués sur bugfix/complete-audit-and-fixes

## Déploiement Web

### Option 1: Déploiement Simple (Recommandé)

#### Prérequis
1. Accès à un serveur web ou Firebase Hosting
2. Domaine configuré (ou IP)
3. HTTPS activé

#### Étapes
1. Les fichiers compilés sont dans `build/web/`
2. Uploader tout le contenu vers votre serveur:
   ```bash
   cd build/web
   # Uploader sur serveur
   scp -r ./* utilisateur@serveur:/var/www/html/divina
   ```

3. Vérifier les CORS si serveur différent de Supabase
4. Vérifier la configuration d'environnement (SUPABASE_URL, etc.)

#### Configuration Supabase pour Web
- API URL: https://ufamochcgwxqwhbzetnz.supabase.co
- Anon Key: (à récupérer de la dashboard Supabase)
- RLS Policies actives

### Option 2: Déploiement Firebase Hosting

```bash
npm install -g firebase-tools
firebase login
firebase init hosting
# Déployer
firebase deploy
```

### Option 3: Déploiement Vercel/Netlify

```bash
# Vercel
vercel deploy build/web

# Netlify
netlify deploy --prod --dir=build/web
```

## Déploiement APK Android

### Prérequis
- Key signing configuré (android/key.properties)
- Google Play Developer Account (si publication requise)

### Étapes
1. Attendre fin de compilation
2. APK généré à: `build/app/outputs/flutter-apk/app-release.apk`
3. Télécharger sur:
   - **Google Play Store** (publication officielle)
   - **Firebase App Distribution** (testing interne)
   - **GitHub Releases** (distribution directe)

### Publication Google Play
```bash
# 1. Préparer release
flutter build appbundle --release

# 2. Upload sur Google Play Console
# - Ouvrir https://console.cloud.google.com
# - Play Console > Upload bundle
# - Télécharger build/app/outputs/bundle/release/app-release.aab
```

## Vérification Post-Déploiement

### Checklist Web
- [ ] Site accessible via domaine
- [ ] HTTPS fonctionne
- [ ] Connexion Supabase OK
- [ ] Auth fonctionne (login/logout)
- [ ] Vues statiques chargent
- [ ] API calls fonctionnent
- [ ] Storage (images) fonctionne
- [ ] Pas d'erreurs console

### Checklist APK
- [ ] Installation réussit
- [ ] Première connexion OK
- [ ] Dashboard charge
- [ ] Ventes peuvent être créées
- [ ] Synchronisation Supabase OK
- [ ] Photos peuvent être prises
- [ ] Scanner code barre fonctionne
- [ ] Pas de crash au changement d'onglet

## Rollback Plan

### Si Problème Détecté
1. **Web**: Revertir à version précédente sur serveur
2. **APK**: 
   - Retirer de Google Play
   - Communiquer nouveau lien APK aux utilisateurs
   - Préparer hotfix

### Git Rollback
```bash
# Revenir à commit stable
git revert <bugfix/complete-audit-and-fixes>
git push origin main
```

## Monitoring Post-Déploiement

### Métriques à Surveiller
1. **Performance**: Charge du site, temps de réponse API
2. **Errors**: Console logs, Supabase function logs
3. **Usage**: Nombre d'utilisateurs connectés
4. **Crashes**: Rapports d'erreurs APK (si Google Play)

### Outils
- Supabase Dashboard: Logs et statistiques
- Google Play Console: APK downloads et crashes
- Google Analytics: Traffic web
- Sentry (optionnel): Error tracking

## Support et Troubleshooting

### Erreur: "Cannot connect to Supabase"
- Vérifier internet connection
- Vérifier Supabase projet en ligne
- Vérifier clés API
- Vérifier CORS settings

### Erreur: "RLS policy denies access"
- Vérifier utilisateur a bon rôle
- Vérifier RLS policies dans Supabase
- Vérifier public.current_employe_role() fonctionne

### Erreur: "Migration not applied"
- Vérifier sur Supabase: Select * from storage.migrations
- Réappliquer migration si nécessaire

## Calendrier Recommandé

1. **Jour 1**: Déployer Web
   - Tester fonctionnalités critiques
   - Laisser quelques heures de validation

2. **Jour 2**: Déployer APK
   - Upload sur Play Store ou distribution directe
   - Communiquer lien aux utilisateurs

3. **Jour 3-7**: Monitoring
   - Surveiller erreurs et feedback
   - Préparer hotfixes si nécessaire

## Notes Importantes

- **Ne pas supprimer** branche bugfix/complete-audit-and-fixes avant 1-2 semaines
- **Sauvegarder** base de données Supabase avant déploiement (fait dans la session)
- **Communiquer** aux utilisateurs les changements et améliorations
- **Documenter** tout problème trouvé pour prochaines sessions
