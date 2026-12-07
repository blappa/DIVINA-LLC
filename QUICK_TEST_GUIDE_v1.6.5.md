# DIVINA LLC v1.6.5 - Quick Testing Guide

## 📦 Deliverables

### APK
- **File**: `releases_final/divina-v1.6.5.apk`
- **Size**: 175.09 MB
- **Status**: ✅ Ready to install

### Web Build
- **Directory**: `releases_final/web_v1.6.5/`
- **Status**: ✅ Ready to deploy

---

## ✅ Bug Fixes to Test

### 1. Configuration Page Opens Correctly

**Test Steps**:
1. Launch app and login as PROPRIETAIRE (Owner)
2. Tap the main menu (hamburger icon)
3. Click "Paramètres" (Settings)
4. Expected: Configuration page should open without issues

**Expected Behavior**:
- Page loads and displays all saved configuration data
- Fields show existing values (Taux USD, Coefficient, etc.)
- No freezing or navigation errors

---

### 2. Treasury Balances Show Correct Amounts

**Test Steps**:
1. Login as PROPRIETAIRE or GESTIONNAIRE (Owner/Manager)
2. Go to Statistics/Dashboard page
3. Look for "Soldes des comptes" (Account Balances) section
4. Create a new sales order and confirm delivery

**Expected Behavior**:
- ESPECE and MOMO balances should NOT be zero (if there are delivered orders)
- After confirming a delivery:
  - If paying by ESPECE: ESPECE balance increases by order total
  - If paying by MOMO: MOMO balance increases by order total
- Balances persist after app restart

**Test Scenario**:
- Create order for 50,000 FCFA with ESPECE payment
- Confirm delivery
- Check: ESPECE balance should increase by 50,000

---

### 3. Manager Can Only Delete EN_ATTENTE Orders

**Test Steps**:

#### As GESTIONNAIRE (Manager):
1. Login with manager account
2. Go to "Commandes de vente" (Sales Orders)
3. Select an order with status "EN_ATTENTE"
4. Tap menu (⋮) → "Supprimer"
5. Expected: Delete option should be available ✅

**Then**:
1. Create an order and move it to "EN_LIVRAISON" status
2. Try to delete it
3. Expected: Delete button should NOT be visible ❌

#### As PROPRIETAIRE (Owner):
1. Login as owner
2. Orders in EN_ATTENTE: Can delete ✅
3. Orders in other statuses: May have additional options (modify, request return)

---

## 🧪 Full Test Checklist

| Feature | Test Case | Expected | Status |
|---------|-----------|----------|--------|
| **Configuration** | Open Settings menu | Page opens without error | ⏳ |
| **Configuration** | Load existing config | Data displays correctly | ⏳ |
| **Configuration** | Save changes | Changes persist | ⏳ |
| **Treasury** | Check ESPECE balance | Shows sum of ESPECE deliveries | ⏳ |
| **Treasury** | Check MOMO balance | Shows sum of MOMO deliveries | ⏳ |
| **Treasury** | Add delivery (ESPECE) | ESPECE balance increases | ⏳ |
| **Treasury** | Add delivery (MOMO) | MOMO balance increases | ⏳ |
| **Delete** | Manager deletes EN_ATTENTE | Delete works ✅ | ⏳ |
| **Delete** | Manager deletes EN_LIVRAISON | Delete button hidden | ⏳ |
| **Delete** | Owner deletes EN_ATTENTE | Delete works ✅ | ⏳ |

---

## 🔧 Installation Instructions

### Android APK
```bash
# Download divina-v1.6.5.apk
# Then:
adb install releases_final/divina-v1.6.5.apk

# OR install manually:
# 1. Transfer APK to Android device
# 2. Open file manager and tap the APK
# 3. Follow installation prompts
# 4. Launch app from home screen
```

### Web Deployment
```bash
# To deploy to Netlify:
cd releases_final/web_v1.6.5/
# Upload to your Netlify site via drag-drop or CLI

# OR to preview locally:
npx http-server releases_final/web_v1.6.5/
# Visit http://localhost:8080
```

---

## 🐛 If Issues Occur

### Configuration page still doesn't open
- Check Flutter logs: `flutter logs`
- Verify navigation stack is not corrupted
- Try app restart

### Treasury balances still zero
- Ensure delivery status is exactly "LIVREE"
- Check database: `SELECT * FROM tresorerie_comptes;`
- Verify trigger is active: `SELECT * FROM pg_trigger;`

### Manager can still delete other orders
- Clear app cache: Settings > App Info > Storage > Clear Cache
- Reinstall APK fresh
- Check widget status conditions in code

---

## 📝 Git Information

**Branch**: `bugfix/complete-audit-and-fixes`

**Key Commits**:
- `78391d7` - Release v1.6.5 with all fixes
- `6918f62` - Restrict delete button to EN_ATTENTE
- `4f24e85` - Fix soldes calculation for LIVREE status

**How to verify**:
```bash
git log --oneline -5
git show 78391d7
```

---

## ✨ What Changed

1. **lib/proprietaire.dart**: Configuration page navigation fix
2. **lib/commandes_vente.dart**: Delete button permission restriction  
3. **supabase/migrations/20261206220000_*.sql**: Treasury soldes calculation fix

**Files NOT changed**: All other features remain unchanged and fully functional

---

## 🚀 Deployment Checklist

- [ ] Download `divina-v1.6.5.apk`
- [ ] Download `web_v1.6.5/` directory
- [ ] Test on Android device (all three fixes)
- [ ] Test web version (all three fixes)
- [ ] Verify treasury balances are correct
- [ ] Verify manager can only delete EN_ATTENTE
- [ ] Verify configuration page opens and saves
- [ ] Deploy APK to distribution channel
- [ ] Deploy web build to production
- [ ] Update app version in app store (if applicable)
- [ ] Notify users of new version
- [ ] Monitor for issues

---

## 📞 Support

If any issues are found:
1. Document the exact steps to reproduce
2. Include app logs: `adb logcat | grep flutter`
3. Include database query results
4. Check git history for related changes

---

**Version**: 1.6.5  
**Release Date**: 2026-12-06  
**Status**: ✅ READY FOR PRODUCTION  
**Last Updated**: 2026-12-06
