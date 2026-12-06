# Shopping Cart - Quick Reference Guide

## Overview
Shopping cart functionality added to `/lib/publicites.dart` for the advertising/publicity module.

## Key Features

### 1. Article Ordering
- Articles from ad appear first in their specified order
- Other articles appear after
- **Method**: `_getOrderedArticles()` on line 721

### 2. Cart Dialog
- Shows selected items with quantities and prices
- Displays total
- Options to continue shopping or proceed to order
- **Method**: `_showCartDialog()` on line 758

### 3. Customer Form Integration
- Opens `NouvelleCommandeVentePage` with pre-filled quantities
- Customer enters delivery details
- Order created through proper form
- **Method**: `_ouvrirFormulairePrincipale()` on line 841

## UI Components

### Bottom Action Bar
```
+-----------------------------------+-----------------------------------+
|       PANIER (3)                  |       CRÉER COMMANDE              |
+-----------------------------------+-----------------------------------+
```

- **Left Button**: "PANIER (N)" - Shows cart summary
- **Right Button**: "CRÉER COMMANDE" - Opens order form

## Data Flow

```
User opens ad
    ↓
Opens _PageBonCommande
    ↓
Selects quantities
    ↓
Clicks "PANIER (N)" or "CRÉER COMMANDE"
    ↓
If "PANIER (N)":
    Shows cart dialog
    → Can view items and totals
    → Continue Shopping (closes dialog)
    → Create Command (proceeds below)
    ↓
Opens NouvelleCommandeVentePage
    ↓
Pre-filled with quantities from cart
    ↓
User enters customer details
    ↓
Order created
    ↓
Returns to ad list
```

## Code References

### Method: _getOrderedArticles()
**Location**: Line 721
**Returns**: `List<Produit>`
**Purpose**: Sort articles by ad's specified order

```dart
// Articles from ad appear first in order, others follow
final orderedArticles = _getOrderedArticles();
```

### Method: _getCartItems()
**Location**: Line 747
**Returns**: `List<({Produit produit, int quantite})>`
**Purpose**: Get items with quantity > 0

```dart
// Only items with quantity > 0 are included
final cartItems = _getCartItems();
```

### Method: _showCartDialog()
**Location**: Line 758
**Returns**: `Future<void>`
**Purpose**: Display cart summary in dialog

```dart
// Shows cart dialog when "PANIER (N)" clicked
await _showCartDialog();
```

### Method: _ouvrirFormulairePrincipale()
**Location**: Line 841
**Returns**: `Future<void>`
**Purpose**: Open customer form with pre-filled data

```dart
// Opens NouvelleCommandeVentePage with quantities
// Pre-fills: role='GESTIONNAIRE', quantitesInitiales=cart items
await _ouvrirFormulairePrincipale();
```

### Method: _crierCommande()
**Location**: Line 874
**Returns**: `Future<void>`
**Purpose**: Handle create order button

```dart
// Delegates to _ouvrirFormulairePrincipale()
await _crierCommande();
```

## UI Widget Structure

### Bottom Action Bar (Lines 965-989)
```dart
Row(
  children: [
    Expanded(
      child: OutlinedButton(
        onPressed: _occupe ? null : _showCartDialog,
        child: Text('PANIER (${cartItems.length})'),
      ),
    ),
    SizedBox(width: 8),
    Expanded(
      child: FilledButton(
        onPressed: _occupe ? null : _crierCommande,
        child: Text('CRÉER COMMANDE'),
      ),
    ),
  ],
)
```

## State Management

### _quantites Map
- Key: Article code (String)
- Value: Quantity (int)
- Updated by text field onChange
- Initial value: 1 for each article

```dart
_quantites = {for (final p in widget.produits) p.code: 1};
```

### _occupe Flag
- Tracks whether operation is in progress
- Disables buttons when true
- Shows loading spinner on button

## Integration Points

### With NouvelleCommandeVentePage
```dart
NouvelleCommandeVentePage(
  role: 'GESTIONNAIRE',
  quantitesInitiales: quantitesInitiales,  // Map<String, int>
)
```

### With PublicitesPage
```dart
// Called when _PageBonCommande returns after order creation
widget.onCommande()  // Refreshes ad list
```

## Error Handling

### Empty Cart Validation
```dart
if (cartItems.isEmpty) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Sélectionnez au moins un article.')),
  );
  return;
}
```

### Context Safety
```dart
if (!mounted) return;  // Always check before showing dialogs
```

## Performance Tips

1. **Article Sorting**: Only happens once per build
2. **Cart Filtering**: O(n) linear scan
3. **Dialog Rendering**: Efficient for typical cart sizes (10-100 items)
4. **No Database Calls**: All cart operations in-memory

## Common Scenarios

### Scenario 1: User Wants to Review Cart
1. Click "PANIER (N)" button
2. View cart dialog
3. Click "CONTINUER SHOPPING"
4. Modify quantities as needed
5. Click "CRÉER COMMANDE" to finalize

### Scenario 2: User Wants to Update Quantity
1. Modify quantity in text field
2. Cart count updates automatically
3. Total recalculated
4. Click "CRÉER COMMANDE" with updated quantities

### Scenario 3: User Cancelled Order
1. Opens customer form from cart
2. Clicks back/cancel
3. Returns to _PageBonCommande
4. Quantities preserved
5. Can modify and retry

### Scenario 4: Multiple Articles from Ad
1. Ad specifies 5 articles in order: [A, C, B, D, E]
2. Open _PageBonCommande
3. Articles display as: A, C, B, D, E (not alphabetical)
4. This order is preserved throughout the page

## Troubleshooting

### Cart Shows Wrong Count
- Check `_getCartItems()` filters correctly
- Verify quantity > 0 check

### Articles in Wrong Order
- Check ad's `publicite_articles` field
- Verify `_getOrderedArticles()` sorting logic

### Order Form Not Opening
- Check `mounted` flag before navigation
- Verify `NouvelleCommandeVentePage` accepts parameters
- Check `quantitesInitiales` is correctly built

### Empty Cart Error Appears
- Ensure at least one article has quantity > 0
- Check TextField update logic

## Debugging

### Print Cart Items
```dart
final items = _getCartItems();
print('Cart items: ${items.length}');
for (var item in items) {
  print('  ${item.produit.code}: ${item.quantite}');
}
```

### Print Order Mapping
```dart
final quantitesInitiales = <String, int>{
  for (final item in cartItems) item.produit.code: item.quantite,
};
print('Quantities to pass: $quantitesInitiales');
```

### Print Article Order
```dart
final orderedArticles = _getOrderedArticles();
print('Article order: ${orderedArticles.map((a) => a.code).toList()}');
```

## Related Files

- `/lib/commandes_vente.dart` - NouvelleCommandeVentePage
- `/lib/publicites.dart` - Main implementation
- `/lib/app.dart` - Produit class, constants
- `/lib/supabase_service.dart` - Supa service calls

## Version History

- **v1.0** (2026-12-05): Initial shopping cart implementation
  - Article ordering by ad sequence
  - Cart review dialog
  - Integration with customer form
  - Pre-filled quantities
