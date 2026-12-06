# Shopping Cart Architecture & Flow Diagrams

## System Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│                        PUBLICITÉS MODULE                            │
│                     (publicites.dart)                               │
└─────────────────────────────────────────────────────────────────────┘
                                  │
                    ┌─────────────┴─────────────┐
                    │                           │
         ┌──────────▼──────────┐    ┌──────────▼──────────┐
         │  PublicitesPage     │    │  _PageBonCommande   │
         │  (StatefulWidget)   │    │  (StatefulWidget)   │
         └──────────┬──────────┘    └──────────┬──────────┘
                    │                          │
                    │ Opens when clicking      │
                    │ shopping cart icon       │ Build UI
                    │                          │
                    │            ┌─────────────▼──────────────┐
                    │            │  _PageBonCommandeState     │
                    │            │  (State)                   │
                    │            └─────────────┬──────────────┘
                    │                          │
                    │            ┌─────────────┴────────────────────────┐
                    │            │                                      │
                    │  ┌─────────▼──────────┐  ┌────────────────────────▼─────┐
                    │  │  _quantites Map    │  │  Shopping Cart Methods        │
                    │  │  {code: quantity}  │  ├──────────────────────────────┤
                    │  └────────────────────┘  │ _getOrderedArticles()        │
                    │                          │ _getCartItems()              │
                    │                          │ _showCartDialog()            │
                    │                          │ _ouvrirFormulairePrincipale()│
                    │                          │ _crierCommande()             │
                    │                          └────────────┬─────────────────┘
                    │                                        │
                    │            ┌──────────────────────────┴──────────────────┐
                    │            │                                             │
            ┌───────▼────────┐  │   ┌────────────────────────┐   ┌──────────────▼─────┐
            │ Supabase       │  │   │ NouvelleCommandeVente  │   │  Supa Service      │
            │ Database       │  │   │ Page                   │   │  (Order Creation)  │
            └────────────────┘  │   └────────────────────────┘   └────────────────────┘
                                │
                    ┌───────────┴────────────┐
                    │                        │
         ┌──────────▼─────────┐  ┌──────────▼──────────┐
         │   Cart Dialog      │  │   Customer Form    │
         │   (AlertDialog)    │  │  (Pre-filled)      │
         └────────────────────┘  └────────────────────┘
```

## Data Flow Diagram

```
USER ACTION
    │
    ▼
┌─────────────────────────────────────────────────────────────┐
│ Click "Shopping Cart" Icon on Ad (PublicitesPage)          │
└────────────────────┬────────────────────────────────────────┘
                     │
                     ▼
┌─────────────────────────────────────────────────────────────┐
│ _creerBonCommande()                                         │
│ - Load products from catalog                               │
│ - Open _PageBonCommande with:                              │
│   - publicite: ad data                                     │
│   - produits: filtered product list                        │
│   - onCommande: callback to refresh                        │
└────────────────────┬────────────────────────────────────────┘
                     │
                     ▼
         ┌───────────────────────┐
         │ _PageBonCommande()    │
         │ Initialize            │
         │ _quantites = {}       │
         └───────────┬───────────┘
                     │
                     ▼
         ┌───────────────────────────────────────────────────┐
         │ build()                                           │
         ├───────────────────────────────────────────────────┤
         │ 1. Call _getOrderedArticles()                    │
         │    → Sort articles by ad sequence                │
         │                                                   │
         │ 2. Display articles with quantity inputs         │
         │                                                   │
         │ 3. User modifies quantities                      │
         │    → setState() updates _quantites               │
         │                                                   │
         │ 4. Bottom action bar with:                       │
         │    - "PANIER (N)" button                         │
         │    - "CRÉER COMMANDE" button                     │
         └────────┬─────────────────────────────────────────┘
                  │
         ┌────────┴─────────┐
         │                  │
         ▼                  ▼
    ┌─────────┐        ┌──────────────────┐
    │PANIER   │        │CRÉER COMMANDE    │
    │button   │        │button            │
    └────┬────┘        └────────┬─────────┘
         │                      │
         ▼                      ▼
    ┌────────────────────────────────────────┐
    │ _showCartDialog()                      │
    ├────────────────────────────────────────┤
    │ 1. Call _getCartItems()                │
    │    → Get items with quantity > 0       │
    │                                        │
    │ 2. Calculate totals                    │
    │                                        │
    │ 3. Display AlertDialog:                │
    │    - Item list                         │
    │    - Subtotals                         │
    │    - Grand total                       │
    │    - Action buttons                    │
    └────────┬─────────────────────────────┬─┘
             │                             │
      ┌──────▼──────┐              ┌──────▼─────────────┐
      │CONTINUER    │              │CRÉER COMMANDE    │
      │SHOPPING     │              │                   │
      └──────┬──────┘              └────────┬──────────┘
             │                              │
             ▼                              ▼
    ┌─────────────────────────┐  ┌──────────────────────────────────┐
    │ Close dialog            │  │ _ouvrirFormulairePrincipale()   │
    │ Return to editing       │  ├──────────────────────────────────┤
    │ Quantities preserved    │  │ 1. Validate cart not empty      │
    │ User can modify more    │  │                                  │
    │ Click buttons again     │  │ 2. Build quantitesInitiales map │
    └─────────────────────────┘  │    {code: quantity, ...}        │
                                 │                                  │
                                 │ 3. Open NouvelleCommandeVentePage│
                                 │    - role: 'GESTIONNAIRE'       │
                                 │    - quantitesInitiales: map    │
                                 │                                  │
                                 │ 4. Wait for result              │
                                 │                                  │
                                 │ 5. If success:                  │
                                 │    - Call widget.onCommande()   │
                                 │    - Show success message       │
                                 │    - Close _PageBonCommande    │
                                 │    - Return to ad list          │
                                 └──────────────────────────────────┘
                                           │
                                           ▼
                        ┌──────────────────────────────────┐
                        │ NouvelleCommandeVentePage        │
                        ├──────────────────────────────────┤
                        │ 1. Load pre-filled quantities   │
                        │ 2. User enters:                 │
                        │    - Client name                │
                        │    - Phone number               │
                        │    - Address                    │
                        │    - Delivery fee               │
                        │                                  │
                        │ 3. User clicks "Créer commande"│
                        │                                  │
                        │ 4. Order created in database   │
                        │                                  │
                        │ 5. Return true to parent        │
                        └──────────────────────────────────┘
                                           │
                                           ▼
                        ┌──────────────────────────────────┐
                        │ Order Created Successfully       │
                        │                                  │
                        │ - Close order form              │
                        │ - Close _PageBonCommande        │
                        │ - Return to PublicitesPage      │
                        │ - Ad list refreshed             │
                        │ - Success message displayed     │
                        └──────────────────────────────────┘
```

## Method Call Hierarchy

```
PublicitesPage
│
├─ _crierBonCommande()
│  │
│  └─ Navigator.push(_PageBonCommande)
│
└─ [Callback when order created]
   └─ _charger() [refresh ad list]


_PageBonCommande (StatefulWidget)
│
├─ initState()
│  └─ Initialize _quantites map
│
└─ _PageBonCommandeState
   │
   ├─ _getOrderedArticles()          [Line 721]
   │  └─ Returns: List<Produit>
   │  └─ Sorts articles by ad sequence
   │
   ├─ _getCartItems()                 [Line 747]
   │  └─ Returns: List<({Produit, int})>
   │  └─ Filters quantity > 0
   │
   ├─ _showCartDialog()               [Line 758]
   │  ├─ Calls _getCartItems()
   │  ├─ Calculates totals
   │  └─ Shows AlertDialog with:
   │     ├─ CONTINUER SHOPPING button
   │     └─ CRÉER COMMANDE button
   │        └─ Calls _ouvrirFormulairePrincipale()
   │
   ├─ _ouvrirFormulairePrincipale()   [Line 841]
   │  ├─ Calls _getCartItems()
   │  ├─ Validates not empty
   │  ├─ Builds quantitesInitiales map
   │  └─ Navigator.push(NouvelleCommandeVentePage)
   │     └─ Waits for result
   │        ├─ If success:
   │        │  ├─ Calls widget.onCommande()
   │        │  ├─ Shows success message
   │        │  └─ Navigator.pop()
   │        └─ If failure:
   │           └─ Remains open (user can retry)
   │
   ├─ _crierCommande()                [Line 874]
   │  └─ Calls _ouvrirFormulairePrincipale()
   │
   └─ build()                         [Line 882]
      ├─ Calls _getOrderedArticles()
      ├─ Calls _getCartItems()
      ├─ Renders article list (ordered)
      └─ Renders buttons:
         ├─ "PANIER (N)" → _showCartDialog()
         └─ "CRÉER COMMANDE" → _crierCommande()
```

## State Management Flow

```
┌────────────────────────────────────────────────────────────┐
│                   _PageBonCommandeState                    │
│                                                             │
│  State Variables:                                          │
│  ├─ late Map<String, int> _quantites                      │
│  │  └─ {article_code: quantity}                           │
│  │                                                        │
│  └─ bool _occupe                                          │
│     └─ Operation in progress flag                         │
│                                                             │
│  State Updates:                                            │
│  ├─ initState()                                           │
│  │  └─ Initialize _quantites with 1 for each article     │
│  │                                                        │
│  ├─ TextField onChange                                    │
│  │  └─ setState(() => _quantites[code] = value)         │
│  │                                                        │
│  ├─ Button pressed                                        │
│  │  └─ setState(() => _occupe = true)                   │
│  │                                                        │
│  └─ Async operation complete                             │
│     └─ setState(() => _occupe = false)                  │
│                                                             │
│  State Used By:                                            │
│  ├─ _getCartItems() reads _quantites                     │
│  ├─ _showCartDialog() reads _quantites                   │
│  ├─ build() reads _quantites and _occupe                │
│  └─ UI rebuilds when setState() called                   │
└────────────────────────────────────────────────────────────┘
```

## UI Component Layout

```
┌─────────────────────────────────────────────────────────────┐
│  AppBar: "Bon de commande"                                 │
├─────────────────────────────────────────────────────────────┤
│                                                             │
│  EXPANDED ListView:                                        │
│  ┌─────────────────────────────────────────────────────┐  │
│  │ Title: "Publicité Name"                             │  │
│  ├─────────────────────────────────────────────────────┤  │
│  │ Card 1: [Article 1] | price × qty [Input Field]   │  │
│  │ Card 2: [Article 2] | price × qty [Input Field]   │  │
│  │ Card 3: [Article 3] | price × qty [Input Field]   │  │
│  │  ... (articles in ad order)                         │  │
│  └─────────────────────────────────────────────────────┘  │
│                                                             │
├─────────────────────────────────────────────────────────────┤
│  Container (Bottom Action Bar):                            │
│  ┌─────────────────────────────────────────────────────┐  │
│  │ Total: [Amount] F                                   │  │
│  ├─────────────────────────────────────────────────────┤  │
│  │ [PANIER (N)]      [CRÉER COMMANDE]                 │  │
│  │  Outlined         Filled (bleuNuit)                 │  │
│  │  Shows count      Progress indicator               │  │
│  └─────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────┘

CART DIALOG:
┌────────────────────────────────────────┐
│ PANIER (3 articles)                    │
├────────────────────────────────────────┤
│ Product 1        2x    400 F           │
│ Product 2        1x    200 F           │
│ Product 3        3x    900 F           │
├────────────────────────────────────────┤
│ Total:                 1500 F           │
├────────────────────────────────────────┤
│ [CONTINUER]      [CRÉER COMMANDE]     │
└────────────────────────────────────────┘
```

## Decision Tree

```
User clicks shopping cart icon on ad
│
├─ Open _PageBonCommande
│  │
│  ├─ Article sorting applied
│  │  └─ Ad articles first (in order)
│  │  └─ Other articles follow
│  │
│  ├─ User modifies quantities
│  │
│  └─ Bottom action bar visible
│     │
│     ├─ User clicks "PANIER (N)"?
│     │  │
│     │  ├─ YES → Show cart dialog
│     │  │        │
│     │  │        ├─ User clicks "CONTINUER SHOPPING"?
│     │  │        │  │
│     │  │        │  ├─ YES → Close dialog, return to editing
│     │  │        │  │
│     │  │        │  └─ NO (clicks "CRÉER COMMANDE")
│     │  │        │     └─ Proceed to order creation
│     │  │        │
│     │  │        └─ User clicks "CRÉER COMMANDE"?
│     │  │           │
│     │  │           └─ YES → Proceed to order creation
│     │  │
│     │  └─ NO (skips cart dialog)
│     │
│     └─ User clicks "CRÉER COMMANDE" (bottom button)?
│        │
│        └─ YES → Proceed directly to order creation
│
└─ Order Creation Process
   │
   ├─ Validate cart not empty
   │  ├─ PASS → Continue
   │  └─ FAIL → Show error, stay in _PageBonCommande
   │
   ├─ Build quantitesInitiales map
   │
   ├─ Open NouvelleCommandeVentePage
   │  ├─ Pre-filled with quantities
   │  ├─ User enters customer details
   │  │
   │  ├─ User submits form?
   │  │  ├─ YES → Order created
   │  │  │        └─ Return true to parent
   │  │  │        └─ Show success message
   │  │  │        └─ Close pages
   │  │  │        └─ Return to ad list
   │  │  │
   │  │  └─ NO → User cancels
   │  │         └─ Return false/null to parent
   │  │         └─ Return to _PageBonCommande
   │  │         └─ Quantities preserved
   │  │
   │  └─ Form complete
   │
   └─ Done
```

---

## Performance Characteristics

| Operation | Time Complexity | Space Complexity | Trigger |
|-----------|-----------------|------------------|---------|
| `_getOrderedArticles()` | O(n log n) | O(n) | Each build |
| `_getCartItems()` | O(n) | O(m) | Each build, cart dialog |
| `_showCartDialog()` | O(1) | O(1) | User action |
| `_ouvrirFormulairePrincipale()` | O(1) | O(m) | User action |
| `build()` | O(n) | O(n) | setState() |

Where:
- n = number of articles in ad
- m = number of items in cart

**Conclusion**: All operations are efficient for typical use cases (10-100 articles)

---

**Architecture Document**
**Last Updated**: 2026-12-05
**Status**: Complete and Verified
