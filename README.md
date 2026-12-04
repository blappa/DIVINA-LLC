# Divina LLC

Flutter application for mobile and web, using Supabase Auth and the Supabase
REST API.

## Supabase Auth and database setup

The app signs employees in with their Auth email and password. Do not grant
table access to the `anon` role, and never put a service-role key in the Flutter
app.

1. Back up the database, then apply `supabase/migrations/20261129000000_auth_rls.sql`.
   The migration enables RLS, applies role-based policies, links sales to
   employees, and clears the old plaintext employee login codes.
2. In **Authentication > Users**, choose **Add user** and create the owner with
   an email and a temporary password you choose. Keep that password private.
   Confirm the account appears in the users list. If `auth.users` is empty, do
   not run the linking query yet. Once the account exists, link it to the owner
   employee row in the SQL Editor, replacing both example values:

   ```sql
   update public.employes as e
   set email = u.email,
       auth_user_id = u.id
   from auth.users as u
   where lower(u.email) = lower('owner@example.com')
     and e.nom = 'OWNER_NAME'
     and e.role = 'PROPRIETAIRE';
   ```

   Confirm the statement updates exactly one employee row.
3. Configure the Supabase Auth Site URL and allowed redirect URLs for the
   deployed application (`https://beautiful-sundae-68aea7.netlify.app/**`),
   and configure email delivery so employee invitations and owner password
   recovery links can be received. Set the Auth Site URL to the production app
   URL so recovery emails return to DIVINA. The web client uses the implicit
   auth flow for recovery links so they can be opened in a different browser
   from the one that requested them. Request a fresh reset email after
   deploying an auth-flow change. Expired or used links only allow requesting
   a replacement; the password can be changed only after opening a valid link.
4. In a regular (non-Administrator) PowerShell terminal, install Scoop first if
   the `scoop` command is not recognized. This runs Scoop's official installer:

   ```powershell
   Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
   Invoke-RestMethod -Uri https://get.scoop.sh | Invoke-Expression
   ```

   Then install the Supabase CLI and reopen PowerShell if `supabase` is still
   not found:

   ```powershell
   scoop bucket add supabase https://github.com/supabase/scoop-bucket.git
   scoop install supabase
   supabase --version
   ```

   Then link the project, apply the migration, and deploy the Edge Function.
   Supabase injects the project's secret API key into Edge Functions; do not
   copy it into Flutter, the terminal command, or chat.

   ```powershell
   supabase link --project-ref lhivrbedpirukmzxyorx
   supabase db push --remote
   supabase functions deploy create-employee
   ```

5. Open the app, select **PROPRIETAIRE**, and sign in with the owner's Auth
   email and temporary password. On first sign-in, the app asks the owner to
   choose a new password. The owner can then invite employees from the
   Employees section. Existing employees without an email can be invited by
   editing their profile and adding one; new employees can be invited from the
   same section. Each employee accepts the email invitation and chooses a
   password on first app entry, then signs in with that email and password.
   An email already registered in Auth cannot receive a new invitation; use
   another email or recover the existing account instead.
   Profile edits and access changes target the employee's unique ID, so
   employees with the same surname are modified independently.

The owner menu's **Configuration** page groups data synchronization, user
creation, sales validation, the USD rate and selling-price coefficient, and
shared label dimensions. The existing stock and label-printing shortcuts
remain available.

The `create-employee` Edge Function checks the caller's active owner profile
before inviting a user. Sales are recorded by a database function that checks
stock and writes the sale atomically. RLS restricts reads and writes according
to employee role.

On Android and iOS, employees can opt in to fingerprint or face sign-in after a
successful password login. Credentials are stored in the device's encrypted
secure storage and are only used after the device biometric prompt succeeds.
Web sign-in continues to use email and password.

When importing articles from Excel, the owner must select one active supplier
for the entire workbook. The supplier is saved on each imported article;
articles created before this migration are left unchanged.
The first sheet requires article name or description, quantity, and unit price.
Prices are in USD for foreign suppliers and integer FCFA for Cameroon; an
explicit currency in the column header must match the supplier. If the
supplier's location is unknown, FCFA is used and indicated. Other columns are
ignored. PNG and JPEG photos anchored to one or two cells are imported; the
confirmation dialog shows the number detected, and the success message shows
the number saved. The configured global
USD/FCFA rate is required and must not change during import. The selling price
is the FCFA purchase price multiplied by three. From Articles & stock, the
owner can recalculate selling prices using a coefficient and a new rate;
foreign articles without a USD price are skipped and counted, while local
purchase prices remain in FCFA.
Article thumbnails open a zoomable gallery for sellers, managers and owners.
In the replenishment list, owners see the purchase price in the supplier's
currency; purchase prices are hidden from managers. Selecting an article
prefills its active supplier and known purchase price for the owner, while both
remain editable and the received quantity must be entered.
Owners and managers can add several photos at once, remove photos and select a main photo; removing a photo
from the gallery retains its stored file for historical documents.
On the Articles & stock page, the owner can select an article to edit it and
see its purchase and selling prices; other roles do not see purchase prices.
The page also shows the number of registered articles, not the stock quantity.
In Reprint label, owners and managers can print an A4 PDF of selected article
barcodes or all article barcodes. Individual reprint requests remain available.
Owners can cancel pending reprint requests and delete completed requests from
the same page. Cancellation cannot stop printing already in progress.
Under Employees > Validation des ventes, owners can enable direct approval for
sellers and managers and exclude individual employees. The default requires
owner approval; exclusions remain in effect when direct approval is re-enabled.
Directly approved orders use catalogue prices and the entered delivery fee,
are assigned to their creator, and enter the normal delivery workflow. Existing
orders awaiting approval are unchanged.
Owners and authorized employees can also record payment and confirm delivery
without a driver for an unaccepted delivery offer. Once a driver accepts, the
normal driver and stock handover process must be followed.
The replenishment page shows article images in the list and after selection,
including selection by barcode scan. A selected article's 60 × 40 mm label can
be printed with its photo, name and barcode; printing requires an article photo.
For owner stock receipts, choose a supplier and enter the purchase price in
its currency; the selling price is unchanged. The other currency is calculated
using the global rate, and the operation is rejected if the rate or supplier
location has changed.

For supplier orders, specify whether each supplier is in Cameroon or abroad.
The owner sets a global USD/FCFA rate, also saved when refreshing prices.
Orders use article purchase prices in USD for foreign suppliers,
or the USD price converted and rounded to FCFA per unit for Cameroon. Existing
orders retain their original FCFA amounts; new orders retain their currency and
prices. Before printing or sharing a PDF, choose whether to include purchase
prices and the total. The order form supports barcode scanning and photo-based
selection; photo matches are suggestions that must be checked. The owner can
create a missing article with its photo, supplier-currency purchase price and selling price;
its initial stock is zero and it is added to the order immediately.
Existing suppliers need a location to use FCFA (Cameroon); a supplier without
location uses USD by default, in the form, PDF and Excel exports. The global rate must be configured
before FCFA orders can be created. Older app versions must be updated
to create supplier orders after the currency migration.
While reception is still pending, the owner can postpone the expected delivery
date or cancel the order. Postponing moves the start of the linked simulation
(and its end if needed) to the new date; cancelling marks the simulation as
cancelled and unlocks it so it can be deleted or re-simulated. Changing a
delivery cost also notifies the assigned driver (or all drivers while the
delivery is still open).
Supplier orders start unpaid, including orders created before this change. The
owner can mark an order paid; this locks its linked simulation. Changes to the order, including changes after
payment, update the report while the order remains paid. For each changed order
article, the quantity to sell is the stock recorded in the report plus the
ordered quantity; removing an order line retains only that recorded stock.
Purchase costs, expected revenue, weekly quantities, target shares and the
linked objective are recalculated. Expected revenue per day is the total
expected revenue divided by the report's number of days. Other report articles
retain their quantities. Received units cannot be removed or reduced, and a completed
reception cannot be increased or have articles added.
When editing a supplier order, the article picker shows each available
article's photo and purchase price in the order currency; missing USD prices
are indicated before selection. Added order lines also display their photos.
When an order linked to a simulation contains fewer than 100 units, the owner
can return to increase the objective (200 units are suggested, not required),
or create the order and lock the simulation with a new start date. The end date
and objective tracking dates move with it to preserve the original duration.
If an existing linked order is modified from at least 100 units to fewer than
100, the owner can keep editing its quantities or choose a new start date and
lock the simulation; a paid order remains paid.

The owner simulation report groups articles by supplier, displays their photos,
and exports a single PDF or Excel workbook with the groups, photos and totals.
New simulations preserve the supplier name at the time of the report; older
simulations without a saved supplier show "Fournisseur non renseigné". Export
reports an error if a referenced photo cannot be downloaded or decoded.
The line editor displays the article photo. Purchase costs use the supplier's
currency in the report and exports; sales revenue is in FCFA.
Optional supplier-currency purchase-price bounds and a reference count restrict
new simulations; the requested references are selected randomly. USD price
filters exclude articles without a USD purchase price. Weekly quantities are
rounded up in the report and exports. Before a supplier order is created, the
owner can remove or replace report articles; removal redistributes the target,
and replacements respect the original supplier and price filters. Saved
simulations retain these filters for subsequent replacements.
Opening a saved simulation restores its form, including its supplier, filters,
dates and tracking settings. Before locking, the owner can recalculate and save
the same simulation; a linked unpaid order is synchronized. Changing the
order's supplier is only possible before receipt. Selecting all suppliers keeps
the order's supplier and includes only its articles in the order. Locked forms
are read-only. Missing historical settings are identified rather than guessed.
Multiple objectives can be followed simultaneously. A simulation is upcoming
before its start, in progress from its start, failed after its deadline if its
target is not met, or successful (late if reached after the first deadline).
Relaunching extends the same simulation, keeping sales since its start and the
original deadline for determining whether success is late.
Only one saved simulation report can be open at a time: use its eye button
again to close it before opening another. Unsaved line edits require confirmation
before the report closes.

The manager dashboard's recent-sales list scrolls and shows article photos.
New sales retain the article code and photo; historical order sales recover
them only when the corresponding line is unambiguous. Older sales without an
identifiable article use the default image instead of guessing.

On the selling page, add articles to the cart using the button or barcode
scanner. Articles appear in a scrollable list; the cart icon shows the number
of selected items and opens a checkout summary with each barcode number.
An article already in the cart cannot be added again from the list or search;
change its quantity in the cart or scan its barcode again to increment it.
Validate the cart to prepare an order and enter the customer and
delivery details. In the order's article picker, scan a barcode or select an
article manually; scanning the same article again increases its quantity.
Seller and manager orders are submitted for owner validation;
the owner can send an order directly for delivery.
The owner can change delivery fees before payment is finalized. The order
total is recalculated, and the change is refused after closure or cancellation.

After accepting any number of deliveries, the assigned person scans every
physical article for each order at the shop; manual barcode entry is available
when necessary. The scan progress is saved independently for each order.
The owner, manager or seller confirms the handover from the order or the
"Retraits à confirmer" list. The delivery deadline starts at confirmation
and is four hours; a delivery cannot be marked delivered beforehand.
A handover not confirmed within two hours of acceptance is automatically
returned to the available deliveries by the existing minute-by-minute server
job. The previous assignee cannot immediately accept that offer again; other
eligible employees have one hour to accept it. Partial scans are
cleared, and notifications are issued. If nobody accepts the renewed offer,
the existing offer-expiration and manual-reactivation rules still apply.
All delivery offers expire one hour after being offered. Drivers may accept
only from 08:00 inclusive until 14:00 exclusive in the Africa/Douala time zone;
sellers, managers and owners remain eligible outside those hours. The
acceptance window continues to run even when drivers cannot accept.
An assignee can reject an accepted delivery. Before handover, it is offered
again immediately; after handover, it stays unavailable until the owner
checks the returned articles and presses "Retour confirmé" in the shop
handover list. A staff member is suspended from accepting deliveries after
the eleventh rejection since their last reactivation. Only the owner can
reactivate this delivery permission, resetting the counter; the owner is
exempt. This does not disable the employee's account.
A shop employee who accepted the delivery may confirm it personally. This
confirmation and barcode entry do not independently verify physical location.
Previously accepted deliveries also require this verification after migration.
The "Non livrée" button appears only after the handover is confirmed; rejecting
an accepted delivery remains available before or after handover.

On the owner's label reprint page, the owner can save a shared label format
(width and height in mm, each greater than 2 mm) or restore the default A4 format.
Once saved, all users' label and barcode printing uses the shared
format, with one label per PDF page; reports and other documents are unaffected.
Label printing fetches the current setting from the server and requires a
connection. Select the same paper size in the printer settings and print at
actual size; printer and browser support for custom paper varies. Check barcode
readability on the chosen label and printer before printing a batch.

The draft-order photo workflow is experimental and disabled by default in builds.
The production web deployment enables it explicitly; the draft migration is
applied to the linked production database.
The experimental interface can mark and share saved photos and import returned
photos with employee confirmation. With `BROUILLONS_VENTE` and
`RECONNAISSANCE_PHOTO` enabled at build time, an imported photo is compared
locally with catalogue images. The employee must confirm a suggested article or
choose manually; these suggestions are not calibrated and cannot reliably
identify an unknown article. Photos of articles absent from the catalogue are
not matched. Images are processed on the device; catalogue image downloads
still require network access. The submitted order detail can display the
proposed and confirmed photos from private storage.
Saving a draft is optional: an owner, manager or seller can submit a photo
order directly. The original photo is added to the article gallery unless a
matching photo is detected. Similarity detection is approximate and may miss
duplicates or consider distinct photos alike; concurrent identical uploads
created through this workflow are additionally deduplicated by fingerprint.
Catalogue photos can only be managed by owners and managers.
Each account can view, edit, submit and delete only its own drafts.
Submission is refused if the creator's role has changed since the draft was
created; the creator can still delete it. The orders and new-order pages show
a red count on the drafts icon when personal drafts
exist; the icon has no count when there are none. Sellers can also open their
own drafts directly from "Mes brouillons" in their menu, with the same count.
Deletion removes the draft's private photos through Storage without touching
catalogue images. If interrupted, the draft remains marked for deletion and
its creator can retry. Photos referenced by submitted orders remain accessible
to users authorized to view those orders.
Real-product accuracy, end-to-end submission, Android device and Storage
security checks are not complete. Use the workflow with employee confirmation
and review these limitations before relying on it for production orders.
The draft SQL tests insert synthetic Storage metadata and must only be run
against an isolated test database. File existence checks do not verify that a
photo actually contains the expected barcode.

The visual model is derived from the Apache-2.0
[ONNX Model Zoo MobileNetV2](https://huggingface.co/onnxmodelzoo/mobilenetv2-12/tree/23a2a25eaaa6fcd61865414c8a1acf13dda66b7a).
Its output was changed from ImageNet class scores to the pooled 1280-element
feature tensor `472`; the original weights were not retrained. The original
model SHA-256 is `c0c3f76d93fa3fd6580652a45618618a220fced18babf65774ed169de0432ad5`
and the modified model SHA-256 is
`7aea38a692b6ad20394f87977d6666e18c8c62b97554517b1de090d1897aa2cf`.
The Apache-2.0 license is in `assets/models/LICENSE`. The self-hosted web
runtime is ONNX Runtime Web 1.30.0 (Microsoft, MIT); its license is in
`web/onnxruntime/LICENSE`.
Android release builds retain ONNX Runtime classes required by its native JNI
bindings through `android/app/proguard-rules.pro`.

The daily sales view shows today's orders and older orders still in progress,
with their current statuses. Owners and managers see all orders, sellers see
orders they created, and drivers see deliveries assigned to them. The daily
total excludes delivery fees and counts only orders delivered and confirmed
today; older standalone sales without a linked delivery are shown separately.
