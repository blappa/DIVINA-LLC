# Guide de Démarrage Rapide - Application DIVINA-LLC

## Installation Web (5 minutes)

### Prérequis
- Serveur web ou account Firebase/Netlify
- Domaine (ou IP statique)

### Étapes
1. **Build est prêt** à: `build/web/`
2. **Uploader fichiers** vers serveur:
   ```bash
   cd build/web
   # Option 1: SCP vers Linux
   scp -r ./* utilisateur@serveur:/var/www/html/divina
   
   # Option 2: Firebase
   firebase deploy
   
   # Option 3: Netlify
   netlify deploy --prod --dir=.
   ```

3. **Vérifier** https://votre-domaine.com/divina

### Configuration Supabase
- Vérifier SUPABASE_URL dans le code
- Vérifier clés API (anon key)
- Vérifier CORS settings

---

## Installation APK Android

### Attendre
- Build APK en cours (~400 secondes)
- Chemin final: `build/app/outputs/flutter-apk/app-release.apk`

### Une fois prêt
1. **Downloader** l'APK
2. **Partager** lien aux utilisateurs OR
3. **Uploader** sur Google Play Store

---

## Vérification Post-Installation

### Web
```
✓ Accès au site
✓ Login fonctionne
✓ Dashboard charge
✓ Pas d'erreurs console
```

### APK
```
✓ Installation OK
✓ Login OK
✓ Dashboard OK
✓ Création vente OK
```

---

## URLs de Production

| Ressource | URL |
|-----------|-----|
| **Supabase API** | https://ufamochcgwxqwhbzetnz.supabase.co |
| **Web App** | À configurer (votre domaine) |
| **APK** | À télécharger depuis build/ |

---

## Troubleshooting Rapide

### "Cannot connect to Supabase"
→ Vérifier connexion internet

### "Login fails"
→ Vérifier credentials Supabase
→ Vérifier RLS policies

### "Data not loading"
→ Vérifier RLS policies
→ Vérifier roles utilisateur

---

## Support

Voir fichiers complètes:
- **PLAN_DEPLOIEMENT.md** - Instructions détaillées
- **DOCUMENTATION_TECHNIQUE.md** - Architecture complète
- **CORRECTIONS_REALISEES.md** - Toutes les fixes appliquées

---

**Version**: 1.6.13+161  
**Status**: ✓ READY FOR PRODUCTION  
**Last Updated**: 2026-12-05
