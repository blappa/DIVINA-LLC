# Plan de Test des 10 Bugs - Version v1.6.14+

## 🔍 Les 10 Bugs à Vérifier

| # | Bug | Description | Statut | Vérification |
|---|-----|-------------|--------|-------------|
| **0** | Solde compte espèce | Commande en espèce: ventes_du_jour se mettent à jour MAIS solde compte espèce ne bouge pas | ❓ TESTING | Passer une commande en espèce, marquer livrée+confirmée, vérifier solde |
| **1** | Bouton "Rejeter" en double | Le bouton "Rejeter la commande" apparaît 2 fois sur la page "Commande à valider" | ❓ TESTING | Ouvrir page "Commande à valider", compter les boutons rejeter |
| **2** | Menu 3 points - commande livrée | Menu 3 points ne devrait PAS s'afficher si commande déjà "livrée et confirmée" | ❓ TESTING | Ouvrir commande livrée+confirmée, vérifier absence menu 3 points |
| **3** | Bouton "Demander le retour" | Doit s'activer après livraison, puis se désactiver après 2 jours (sauf propriétaire) | ❓ TESTING | Vérifier délai 2j et droit propriétaire |
| **4** | Supprimer commande | Bouton supprimer doit être en dehors du menu 3 points + uniquement si NOT "livrée+confirmée" | ❓ TESTING | Vérifier visibilité du bouton supprimer |
| **5** | RLS retour (bug 6 non résolu) | Propriétaire/gestionnaire peuvent-ils soumettre un retour sans erreur 403? | ❓ TESTING | Soumettre un retour, vérifier absence erreur StorageException |
| **6** | Commande retournée crée nouveau statut | Une commande retournée change simplement le statut à "Retournée", met à jour stocks/soldes | ❓ TESTING | Retourner commande, vérifier stocks/soldes se mettent à jour |
| **7** | Modifier articles en attente validation | Propriétaire peut ajouter/supprimer articles + historique conservé | ❓ TESTING | Modifier articles dans commande en attente, vérifier historique |
| **8** | Afficher fournisseur sur articles | Page "Articles et stock": afficher nom fournisseur pour chaque article | ❓ TESTING | Ouvrir "Articles et stock", vérifier colonne fournisseur |
| **9** | Bouton valider dépense d'impression | "Demande à imprimer": ajouter checkmark pour valider (immuable après) | ❓ TESTING | Ouvrir demande d'impression, cliquer checkmark, vérifier immutabilité |

## 📋 Workflow de Test

### Connexion
- Propriétaire: `proprietaire@test.com` / `Test@123456`
- Gestionnaire: `gestionnaire@test.com` / `Test@123456`

### Test Bug 0: Solde Compte Espèce
1. Créer nouvelle commande vente (paiement = "ESPECES")
2. Marquer livrée + confirmée
3. Vérifier:
   - ✅ Ventes du jour augmente
   - ✅ Profit du jour augmente
   - ✅ Solde compte ESPECE augmente (BUG: ce dernier ne bouge pas)

### Test Bug 1: Bouton Rejeter en Double
1. Aller à "Commande à valider"
2. Ouvrir une commande en attente
3. Chercher le bouton "Rejeter"
4. Compter le nombre d'occurrences

### Test Bug 2: Menu 3 Points - Commande Livrée
1. Ouvrir commande "livrée et confirmée"
2. Vérifier: le menu 3 points NE DOIT PAS s'afficher

### Test Bug 3: Bouton Demander Retour - Délai 2 Jours
1. Marquer commande livrée+confirmée (aujourd'hui)
2. Vérifier: bouton "Demander le retour" ACTIF
3. Modifier date_livree à il y a 3 jours
4. Vérifier: bouton "Demander le retour" INACTIF (sauf si propriétaire)

### Test Bug 4: Bouton Supprimer
1. Ouvrir commande NON "livrée+confirmée"
2. Vérifier: bouton "Supprimer" VISIBLE (en dehors du menu 3 points)
3. Ouvrir commande "livrée+confirmée"
4. Vérifier: bouton "Supprimer" INVISIBLE

### Test Bug 5: RLS Retour - Pas d'Erreur 403
1. Ouvrir commande non-retournée
2. Gestionnaire clique "Demander le retour"
3. Remplir formulaire, soumettre
4. Vérifier: ✅ Pas d'erreur `StorageException(...403...)`
5. Propriétaire valide le retour
6. Vérifier: ✅ Pas d'erreur

### Test Bug 6: Commande Retournée - Stocks/Soldes
1. Marquer commande comme retournée
2. Vérifier:
   - ✅ Statut devient "Retournée"
   - ✅ Stock augmente
   - ✅ Ventes du jour diminue (si commande du jour)
   - ✅ Solde ESPECE/MOMO diminue (si payé)

### Test Bug 7: Modifier Articles en Attente
1. Ouvrir commande "En attente de validation"
2. Propriétaire clique "Modifier"
3. Ajoute/supprime articles
4. Valide
5. Vérifier: historique conservé

### Test Bug 8: Afficher Fournisseur
1. Aller "Articles et stock"
2. Vérifier: colonne "Fournisseur" affiche le nom pour chaque article

### Test Bug 9: Checkmark Immuable pour Dépense
1. Ouvrir "Demande à imprimer"
2. Cliquer checkmark (✓)
3. Vérifier: checkmark devient immuable
4. Bouton supprimer SEUL reste actif

---

## ⚠️ Notes

- Bug 0: Affecte directement la trésorerie
- Bug 1: Affecte l'UX (duplication)
- Bugs 2-4: Affectent le workflow commande
- Bug 5: Bloque la fonctionnalité retour
- Bugs 6-9: Nouvelles fonctionnalités

