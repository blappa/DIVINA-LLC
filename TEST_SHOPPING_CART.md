# Shopping Cart Functionality - Test Cases

## Test Scenario 1: Article Ordering
**Setup**: 
- Create a publicité with articles: ["ART001", "ART003", "ART002"]
- When opening _PageBonCommande

**Expected Behavior**:
- Articles display in order: ART001, ART003, ART002 (ad order preserved)
- Any additional articles appear after these

**Test Code Logic**:
```dart
// Ad specifies order
publicite['publicite_articles'] = ["ART001", "ART003", "ART002"]

// _getOrderedArticles() should return
// [Produit(ART001), Produit(ART003), Produit(ART002), ...]
```

---

## Test Scenario 2: Cart Dialog Display
**Setup**:
- Open _PageBonCommande
- Set quantities: ART001=2, ART002=0, ART003=1
- Click "PANIER (N)" button

**Expected Behavior**:
- Dialog shows "PANIER (2 articles)"
- Shows only articles with quantity > 0:
  - ART001 2x (price × 2)
  - ART003 1x (price × 1)
- Displays correct total
- Shows "CONTINUER SHOPPING" and "CRÉER COMMANDE" buttons

**Verification**:
- `_getCartItems()` should return 2 items
- Cart total should equal sum of (price × quantity) for all items

---

## Test Scenario 3: Continue Shopping Flow
**Setup**:
- Open cart dialog
- Click "CONTINUER SHOPPING"

**Expected Behavior**:
- Dialog closes
- Returns to _PageBonCommande
- Quantities remain unchanged
- Can modify quantities again and open cart

**Verification**:
- Dialog dismisses without calling `_ouvrirFormulairePrincipale()`
- Quantities preserved in state

---

## Test Scenario 4: Create Commande from Cart
**Setup**:
- Open cart dialog with items (e.g., ART001=3, ART003=1)
- Click "CRÉER COMMANDE" button in dialog

**Expected Behavior**:
- Dialog closes
- `_ouvrirFormulairePrincipale()` is called
- `NouvelleCommandeVentePage` opens with:
  - `role: 'GESTIONNAIRE'`
  - `quantitesInitiales: {'ART001': 3, 'ART003': 1}`
- User can enter customer details
- Order can be completed

**Verification**:
- Pre-filled quantities match cart selection
- Customer form opens successfully
- Order creation flow works

---

## Test Scenario 5: Create Commande Button (Direct)
**Setup**:
- Open _PageBonCommande with items
- Click "CRÉER COMMANDE" button (bottom of page)

**Expected Behavior**:
- Calls `_ouvrirFormulairePrincipale()` directly
- Same flow as Test Scenario 4
- Opens customer form with pre-filled quantities

**Verification**:
- Both cart dialog button and bottom button work
- Same result regardless of which is used

---

## Test Scenario 6: Empty Cart Validation
**Setup**:
- Open _PageBonCommande
- Set all quantities to 0
- Try to click "CRÉER COMMANDE"

**Expected Behavior**:
- Calls `_ouvrirFormulairePrincipale()`
- Shows error: "Sélectionnez au moins un article."
- Does not open `NouvelleCommandeVentePage`

**Verification**:
- `_getCartItems()` returns empty list
- Validation prevents empty order creation

---

## Test Scenario 7: Order Success Flow
**Setup**:
- Complete Test Scenario 4
- Fill customer details in `NouvelleCommandeVentePage`
- Create order successfully

**Expected Behavior**:
- Order created in database
- Form returns `true`
- Shows success message: "Commande créée avec succès"
- Closes both _PageBonCommande and returns to ad list
- Calls `onCommande()` callback to refresh

**Verification**:
- Ad list updates after order creation
- No errors in order processing
- UI returns to initial state

---

## Test Scenario 8: Order Cancellation
**Setup**:
- Open `NouvelleCommandeVentePage` from cart
- Click back/cancel without creating order

**Expected Behavior**:
- Form returns `false` or null
- Returns to _PageBonCommande
- Quantities preserved
- Can modify and try again

**Verification**:
- Partial navigation handled correctly
- State preserved for retry

---

## Edge Cases

### Edge Case 1: Article Not in Catalog
**Setup**:
- Ad references article code not in product list
- Open _PageBonCommande

**Expected Behavior**:
- Article ignored (filtered in _creerBonCommande)
- Only valid articles displayed

---

### Edge Case 2: Mixed Quantities
**Setup**:
- Some articles with quantity > 1
- Some with quantity = 0
- Some with quantity = 1

**Expected Behavior**:
- Cart shows only quantity > 0 items
- Total calculated correctly
- Each item shows correct quantity and subtotal

**Calculation**:
- Item 1: price=100, qty=0 → not in cart
- Item 2: price=200, qty=3 → shows "3x 600 F"
- Item 3: price=150, qty=1 → shows "1x 150 F"
- Total: 750 F

---

### Edge Case 3: Reordering Articles
**Setup**:
- Ad has articles in specific order
- Article list changes (new articles added)
- Open _PageBonCommande

**Expected Behavior**:
- Ad-specified articles appear first in original order
- New articles appear after
- Order preserved from ad

---

## Integration Tests

### Test: Full Order Workflow
1. Navigate to Publicités page
2. Click ad's shopping cart icon
3. Open _PageBonCommande
4. Verify article order matches ad
5. Set various quantities
6. Open cart dialog
7. Verify cart display
8. Click "CRÉER COMMANDE" in dialog
9. Fill customer form
10. Create order
11. Verify success message
12. Confirm ad list updated
13. Repeat with same ad - should work without issues

---

## Performance Considerations

- `_getOrderedArticles()`: O(n log n) due to sorting - acceptable for typical ad sizes
- `_getCartItems()`: O(n) - linear scan, very efficient
- `_showCartDialog()`: Dialog rendering for 10-100 items should be smooth
- No database calls during cart operations

---

## UI/UX Verification

- [ ] "PANIER (N)" button clearly visible
- [ ] Cart count updates when quantities change
- [ ] Cart dialog scrollable for many items
- [ ] "CRÉER COMMANDE" button accessible from both cart and bottom
- [ ] Success/error messages clear and helpful
- [ ] No memory leaks when opening/closing dialogs
- [ ] Responsive on different screen sizes
