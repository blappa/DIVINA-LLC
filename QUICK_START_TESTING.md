# Quick Start Checklist - 10 Bugs Verification v1.6.16

**APK**: divina-v1.6.16-bug-fixes.apk  
**Status**: 🟢 Ready for Testing  
**Estimated Time**: 2-3 hours

---

## ⚡ QUICK START (5 Minutes)

- [ ] Read `RESUME_EXECUTIF_10_BUGS.md` (5 min)
- [ ] Understand priorities: Bug 0 → Bug 1 → Bugs 5-6
- [ ] Install APK on test device
- [ ] Prepare test accounts

---

## 🎯 Test Priority Order

### 🔴 CRITICAL (Test First - 20 minutes)

**Bug 0: Solde Compte Espèce**
- [ ] Create sale with ESPECES payment: 25000 FCFA
- [ ] Mark LIVREE + CONFIRMEE
- [ ] ✅ Expected: Solde increases by 25000
- [ ] ❌ Bug if: Solde unchanged
- **Ref**: [GUIDE_TEST_COMPLET_10_BUGS.md#test-1](GUIDE_TEST_COMPLET_10_BUGS.md#test-1-bug-0)

**Bug 1: Rejeter Button Double**
- [ ] Open EN_ATTENTE order
- [ ] ✅ Expected: 1 "REJETER LA COMMANDE" button
- [ ] ❌ Bug if: 2 identical buttons
- **Ref**: [GUIDE_TEST_COMPLET_10_BUGS.md#test-2](GUIDE_TEST_COMPLET_10_BUGS.md#test-2-bug-1)

### 🟡 STANDARD (Test Next - 90 minutes)

**Bug 2-9**: Follow test guide in order
- **Ref**: [GUIDE_TEST_COMPLET_10_BUGS.md](GUIDE_TEST_COMPLET_10_BUGS.md)

---

## 📋 Pre-Test Setup

### Database/API
- [ ] Supabase production running
- [ ] All 9 migrations applied
- [ ] Articles exist with suppliers
- [ ] Test accounts active

### Device Setup
- [ ] APK v1.6.16 installed
- [ ] Internet connection stable
- [ ] Location set to Cameroon (if geolocation used)

### Test Data
- [ ] At least 3 articles ready
- [ ] Suppliers with different currencies (USD/FCFA)
- [ ] Empty balance account to verify increases

---

## 🧪 Testing

### Accounts
```
Proprietaire: proprietaire@test.com / Test@123456
Gestionnaire: gestionnaire@test.com / Test@123456
Vendeur: vendeur@test.com / Test@123456
```

### Test Bugs (Use Guide)
1. Bug 0: Solde Espèce ⏳ **5 min**
2. Bug 1: Rejeter Double ⏳ **5 min**
3. Bug 2: Fournisseur ⏳ **5 min**
4. Bug 3: Menu 3 Points ⏳ **5 min** (pre-validated ✅)
5. Bug 4: Proprietaire Return ⏳ **15 min**
6. Bug 5: RLS Return 403 ⏳ **15 min**
7. Bug 6: Return Reversal ⏳ **20 min**
8. Bug 7: Modify Articles ⏳ **15 min**
9. Bug 8: Nom Client Pub ⏳ **15 min**
10. Bug 9: Checkmark Immuable ⏳ **5 min** (pre-validated ✅)

**Total Time**: ~100 minutes (~1.5-2 hours)

---

## ✅ Results Summary

| Bug | Test | Result | Notes |
|-----|------|--------|-------|
| 0 | Solde increases? | ✅ / ❌ | |
| 1 | 1 button only? | ✅ / ❌ | |
| 2 | Supplier shows? | ✅ / ❌ | |
| 3 | Menu hidden? | ✅ / ❌ | (Pre-validated) |
| 4 | No 403 error? | ✅ / ❌ | |
| 5 | No 403 error? | ✅ / ❌ | |
| 6 | Solde reversed? | ✅ / ❌ | |
| 7 | Articles modifiable? | ✅ / ❌ | |
| 8 | Client name prefilled? | ✅ / ❌ | |
| 9 | Checkmark immutable? | ✅ / ❌ | (Pre-validated) |

**Result**: ___ / 10 passed

---

## 🚦 Deploy Decision

### ✅ OK TO DEPLOY IF:
- [ ] Bugs 0, 1 tested successfully
- [ ] Bugs 5-6 (return workflow) complete
- [ ] No 403 StorageException errors
- [ ] No major regressions found

### ⚠️ DO NOT DEPLOY IF:
- [ ] Bug 0 fails (solde not updating)
- [ ] Bug 1 shows button in duplicate
- [ ] Bug 5-6 produce 403 errors
- [ ] Critical regressions found

---

## 📞 Support Reference

**Docs**:
- Quick start: This file (INDEX_VERIFICATION_10_BUGS.md)
- Test procedures: GUIDE_TEST_COMPLET_10_BUGS.md
- Technical details: RAPPORT_COMPLET_10_BUGS_v1.6.16.md
- Executive summary: RESUME_EXECUTIF_10_BUGS.md

**Common Issues**:
- Bug 1 (double button) might be false positive - test to confirm
- Bug 5-6 (403 errors) indicate RLS policy issue - check Migration 5
- Bug 0 (solde not updating) - verify trigger active, payment = ESPECES

---

## ⏱️ Time Estimate

| Phase | Time |
|-------|------|
| Setup | 10 min |
| Test Critical (0, 1) | 10 min |
| Test Standard (2-9) | 90 min |
| Analysis | 20 min |
| **Total** | **~2 hours** |

---

## 🎓 Key Points

✅ **What's Pre-Validated**:
- Bug 3: Menu 3 points hidden logic is correct
- Bug 9: Checkmark immutable is correct

⚠️ **What's Critical**:
- Bug 0: Directly impacts treasury
- Bug 1: Code shows 1 occurrence but needs real test
- Bug 5-6: RLS/return workflow essential

✅ **What's Standard**:
- Bugs 2, 4, 7, 8: Important but non-blocking

---

## 📝 Notes

- Screenshots of failures helpful for debugging
- Test on real device, not emulator if possible
- Ensure good internet connection during tests
- Check Supabase logs if errors occur

---

**Get Started**: 
1. Install APK v1.6.16
2. Read RESUME_EXECUTIF_10_BUGS.md
3. Follow GUIDE_TEST_COMPLET_10_BUGS.md
4. Use this checklist to track progress

**Questions?** See RAPPORT_COMPLET_10_BUGS_v1.6.16.md for technical details.

