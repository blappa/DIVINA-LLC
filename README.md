# Divina LLC

Flutter application for mobile and web, using Supabase Auth and the Supabase
REST API.

## Lightweight Android APKs

Build separate APKs for physical Android devices with:

```powershell
flutter build apk --release --no-pub --dart-define=ENABLE_PUSH=true --split-per-abi --target-platform android-arm,android-arm64
```

The APKs in `build/app/outputs/flutter-apk` target 32-bit ARM and 64-bit ARM
respectively. Publish these APKs and the web application by default; build and
publish a universal APK only when explicitly requested.

## Articles and stock export

The owner-only Excel export in **Articles & stock** includes only the articles matching
the current search and filters. Main photos, barcodes, names and quantities are
selected by default; the barcode is included in the export, and other fields
can be chosen before export. Columns follow that order, then the other selected
fields. After selecting **Export**, choose whether to save
the file or share it. Purchase prices
are available only to owners. A photo that cannot be loaded stops the export
and identifies the affected article. Exported photos use single-cell anchors
for compatible mobile previews. WhatsApp and Files previews on iOS may hide
embedded photos and are read-only; open the workbook in Excel or Numbers.

## Shared sales cart

When creating a sales order, tap an article to add its main photo, or tap its
image to open its gallery, select one or more photos and confirm the selection.
Each different photo creates a separate line; adding the same photo again
increments an existing line. All lines share the article's stock. Availability
is checked when adding quantities and again when the order is submitted, but
stock is not reserved; it is deducted when payment is confirmed. Tap an order
line to change its photo. If another line already
uses the chosen photo, choose whether to merge the lines or keep them separate.
Only the owner can choose between different prices when merging. The selected
photo belongs only to that order; the article's main photo and gallery remain
unchanged. Sales drafts retain the selection when reopened. Sales receipts
include each line's photo when available and indicate unavailable photos.
Photo-search results offer the same gallery selection by tapping an article's
image; tapping the article itself still adds its main photo. The order summary
shows the total number of units across all lines.
Supplier orders retain their existing photo-selection workflow.
Article pickers, including photo-search suggestions, list the most recently
created articles first; the barcode breaks ties in creation time.
In the sales screen, the camera icon beside the search field filters the
catalogue without changing the cart. It checks printed barcodes first and
offers visual suggestions if no matching code is found.

Financial reports attribute order-related sales and treasury movements to the
order's creation date, while retaining the actual operation timestamps. The
statistics page shows profit from recorded sale costs and margin against the
existing net turnover calculation, including treasury deposits and withdrawals.
It refreshes every 30 seconds; margin is unavailable when turnover is zero and
profit is unavailable when a sale cost is missing.
The weekly sales chart can navigate to earlier weeks without changing the
selected period's totals. Percentage comparisons are unavailable when the
previous month's turnover is zero.

Sales orders can include a client payment proof (PDF, JPEG or PNG, up to 6 MB).
An uploaded proof is marked with a star in the order list. Owners, managers and
salespeople may upload it; only owners may replace or delete it. Supplier
payment proofs can be imported with the existing supplier receipt action.

The sales-order list groups its creator, assigned employee, creation-date and
status filters under **Filtres**. The owner can also filter by group; assigned
employees include the delivery person when one has been assigned.
Orders submitted for owner approval display **À valider**. At approval, a
confirmation dialog lets the owner choose whether to associate a withdrawal.

From an empty cart, use the share icon to create a cart or join one with its
invitation code. Share the code only with authorized employees; group
restrictions still apply. The creator prepares the sale, which closes the shared
cart to further scans. If the sale is cancelled, its items remain in the
creator's local cart. Shared sessions expire after one day.

## Supplier order archives

The owner can archive any supplier order without cancelling it. An in-progress
order must be restored before reception can continue. Archived orders can be
removed from the archives; their stock history is retained. Received orders are
archived automatically each day after one calendar month. Restoring an older
received order makes it eligible for automatic archiving again. For orders
received before this feature, the last modification date is used as an
approximation of the reception date.
Supplier-order filters, including archives and group, are grouped under **Filtres**.
For paid and delivered supplier orders, authorized owners and managers can
receive one unit per camera scan while keeping the article list visible. Camera
scans are separated by five seconds; the most recently received line moves to
the top and is highlighted. Barcode and photo search can locate a line without
receiving it; use + to receive or − to undo one unit before closing reception.
Undo adjusts stock and records a stock movement, and is refused if stock is
insufficient. Once every line is received and eligible, reception closes
automatically, the scanner closes, and article search remains available.
Supplier reception barcode sheets are available to both roles. The reception
can be opened directly from the order list by authenticated owners and
authorized managers who can see its group. Connected viewers and active
scanners appear while reception is open; received quantities and the latest
scanner are synchronized across screens. In reception mode, recent scans move
to the top and the latest scanned article is brought into view. Filters
distinguish completed and pending lines.

For stock replenishment, owners and managers use a popup on phones and a
side-by-side catalogue and entry panel on wider screens. On the owner dashboard,
selecting a stock alert opens its entry panel beside the alert list on laptops.

All owners can access the shared treasury balances regardless of their group;
treasury history remains subject to existing group visibility rules.

## Supplier order families and payments

A parent order receives a sequential `CF-000000-0000001`-style reference;
suborders append `/001`, `/002`, and so on. When existing orders are first
renumbered, active orders come first in creation order, followed by archived,
deleted and cancelled orders. All assigned numbers remain reserved.

A parent supplier order shows its suborders and family article counts; each
suborder opens its own photo-enabled detail view. Owners record payments
against individual article lines and can review the family payment history
with its associated articles. Refunds remain linked to the original payment.
Internal USD treasury movements use the single USD/FCFA rate set in
**Configuration**; supplier-order screens do not accept a separate rate.
Parent PDF and Excel exports include the family articles and payment status,
and owner exports also include receipts attached to the parent or its
suborders. Manager views and exports omit supplier identity and purchase
prices.

## Rewarded expenses

An expense may include an optional description. The expenses page shows the
creator and description when available, and groups its employee, date and
owner-only group filters under **Filtres**. Filters also apply to approval
requests and archives, without changing role-based visibility.
The owner's dashboard displays only expenses from the current Cameroon day;
earlier expenses remain accessible in the expenses page and archives.
The migration `20261214063133_auteurs_demandes_depenses.sql` is required for
managers to see the names of employees whose requests they can validate.

The owner may mark a new expense or an expense being approved as rewarded. Its withdrawal and matching
compensation are recorded atomically against the same account and reference.
The movement-history report can combine rewarded expenses with order
withdrawals, show their reconciliation difference, and export the selection to
PDF. Reward reconciliation history is retained if the expense is later deleted.
When both categories are selected, the global signed difference is withdrawals
minus orders plus rewarded expenses minus rewards. Individual differences remain
visible even when they offset one another.
Movement-history filters are grouped under **Filtres**; the PDF action remains
available when the filters are closed.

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
3. Set the Supabase Auth Site URL to the deployed application
   (`https://beautiful-sundae-68aea7.netlify.app`) so employee invitations and
   password recovery links return to DIVINA. Employee invitations use a
   one-time link that the owner copies. Only email-based password recovery
   requires an email delivery service. The web client uses the implicit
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

   Use the project reference from `_supabaseUrl` in `lib/app.dart`. Deploy the
   invitation function separately from the Flutter builds and database
   migrations. Supabase injects the secret API key into Edge Functions.
   Keep it out of Flutter, terminal commands and chat.

   ```powershell
   $projectRef = 'vwptkubdxljzrvzmqfgf'
   supabase link --project-ref $projectRef
   # For database setup, review pending migrations before applying them.
   supabase db push --dry-run --remote=$projectRef
   supabase functions deploy create-employee --remote=$projectRef --use-api
   supabase functions list --remote=$projectRef
   curl.exe -i -X OPTIONS "https://$projectRef.supabase.co/functions/v1/create-employee"
   ```

   Confirm that `create-employee` is active with JWT verification enabled and
   that the preflight returns HTTP 200. This check sends no invitation.

5. Open the app, select **PROPRIETAIRE**, and sign in with the owner's Auth
   email and temporary password. On first sign-in, the app asks the owner to
   choose a new password. The owner can then invite employees from the
   Employees section. Existing employees without an email can be invited by
   editing their profile and adding one; new employees can be invited from the
   same section. In **Lien d’invitation**, choose **COPIER LE LIEN** before
   closing the dialog. Deliver the one-time link privately to the intended
   employee. DIVINA sends no automatic email. The employee opens the link,
   chooses a password, then signs in with their email and password.
   An email already registered in Auth cannot receive a new invitation; use
   another email or recover the existing account instead.
   Profile edits and access changes target the employee's unique ID, so
   employees with the same surname are modified independently.

The owner menu's **Configuration** page groups data synchronization, user
creation, sales validation, the USD rate and selling-price coefficient, and
shared label dimensions. The existing stock and label-printing shortcuts
remain available.

In Statistics, the owner can filter withdrawals linked to sales orders by
multiple order creators and by the order creation date. These filters combine
with the existing withdrawal-date filter and apply to the printed report.
The withdrawal report compares gross order amounts with withdrawals; sale
reversals remain visible but are excluded from withdrawal totals, and
withdrawal reversals are not deducted.
In an order awaiting validation, a manager may save a payment method for the
owner to review. After validation, managers can only view it; sellers can view
it after validation, and the owner retains the existing modification rights.
For orders ready for delivery or in transit, owners, managers and authorized
sellers can print a receipt from the order's three-dot menu. Drivers cannot
print receipts. The receipt includes a barcode that can be scanned to search
for an accessible order and does not include purchase prices.

The `create-employee` Edge Function checks the caller's active owner profile
before inviting a user. Sales are recorded by a database function that checks
stock and writes the sale atomically. RLS restricts reads and writes according
to employee role.

On Android and iOS, employees can opt in to fingerprint or face sign-in after a
successful password login. Credentials are stored in the device's encrypted
secure storage and are only used after the device biometric prompt succeeds.
Web sign-in continues to use email and password.

## Android push notifications

Push support is disabled unless the Android build uses
`--dart-define=ENABLE_PUSH=true`. Deploy the push migration and the
`notifications-push` Edge Function before enabling it in a build. Other
platforms continue using the existing local notifications.
Local alerts with an event identifier are recorded per user on the device.
On Android, the app checks whether that device has a queued or sent push for
the event before displaying a local alert; expired unsent pushes can fall back
to local delivery. Android suppresses repeat alerts while a notification with
the same tag remains visible. FCM retries after an ambiguous network failure
cannot guarantee exactly-once delivery.

The function requires the `FIREBASE_SERVICE_ACCOUNT` JSON and a random
`PUSH_DISPATCH_SECRET` of at least 32 characters as Edge Function secrets.
Configure them through Supabase's secret management; never put the Firebase
private key in the repository, the mobile app, or chat. Supabase supplies
`SUPABASE_URL` and `SUPABASE_SECRET_KEYS` automatically. The function verifies
the dispatch secret itself; its configuration intentionally disables the
gateway's JWT check because the caller is a scheduled server job.

Configure a once-per-minute Supabase Cron job to POST to the deployed function
using `pg_net`. Store the function URL and the same dispatch secret in Supabase
Vault under `push_function_url` and `push_dispatch_secret`, then use:

```sql
select cron.schedule('notifications-push', '* * * * *', $job$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets
            where name = 'push_function_url'),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-push-secret', (select decrypted_secret from vault.decrypted_secrets
                        where name = 'push_dispatch_secret')
    ),
    body := '{}'::jsonb
  );
$job$);
```

Enable the `pg_cron`, `pg_net` and Vault extensions first. Monitor function and
cron errors: failed sends are retried, and accepted sends may be retried if
confirmation fails. Android notification tags limit duplicate displays but
cannot guarantee exactly-once delivery. Delivery proposals expire after ten
minutes; Google does not guarantee delivery, and force-stopped Android apps
must be reopened. Test sign-in, sign-out, permission denial, notification
opening and delivery alerts on an actual Android device before release.
The dispatch secret is temporarily visible to database login roles in the
pg_net request queue; restrict direct database access accordingly.
The last registered token is kept in encrypted device storage so it can be
removed on rotation or sign-out even after an application restart.

Owners can import an Excel file and update existing articles by barcode.
Missing or empty fields are preserved; a supplied quantity replaces the stock
and records an adjustment. A row without a barcode creates an article with a
temporary code only if no article has the same complete name. Unknown codes,
matching names, archived articles and incomplete rows remain in the persistent
**Stock > Imports en attente** report, where the owner can correct, create or
ignore them. The catalogue and duplicate check are shared across groups.
New articles require a name, quantity, purchase price and an unambiguous active
supplier. Photos are ignored by default. If photo verification is selected,
photos with an identifiable source are added only when absent from the article's
gallery, without replacing an existing main photo. Photos without a reliable
source identifier are reported and not added. Prices are in USD for foreign
suppliers and FCFA for Cameroon; an explicit currency must match the supplier.
The configured global
USD/FCFA rate is required when importing purchase prices and must not change
during import. For new articles without a selling price, the selling price is
the FCFA purchase price multiplied by three. From settings, the owner can
recalculate selling prices using a coefficient and a new rate;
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
The search field filters articles by name or barcode; its scanner searches for
the exact scanned code while keeping the other filters active.
Article searches are also available in stock alerts and archives, sales and
supplier-order article lists, delivery and withdrawal details, and simulation
reports. Filtering does not change selected quantities, prices or totals.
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
Supplier-order cards keep reception prominent and group other available
actions under **Plus d’actions**, including barcode sheets and cancellation.
Action availability still depends on the employee's role and the order status.
Cancelled orders automatically appear in **Archives**; the owner may also
archive any order using the three-dot menu. Archived orders can be opened read-only, restored
by the owner to their previous status, or removed from the application with
confirmation. Removal retains the order and its lines internally to preserve
stock history. Restoring a cancelled order also restores its linked simulation
when its original state is available and unchanged; otherwise an explicit
error prevents an inconsistent restoration. Older cancelled orders with linked
simulations lack this original snapshot and cannot be restored automatically.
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
Purchase totals include only quantities to order, with separate FCFA and USD
amounts, including zero totals in the recorded supplier currencies; missing
currency or USD prices are identified as incomplete.
Optional supplier-currency purchase-price bounds and a reference count restrict
new simulations; the requested references are selected randomly. USD price
filters exclude articles without a USD purchase price. Weekly quantities are
rounded up in the report and exports. Before a supplier order is created, the
owner can remove or replace report articles; removal redistributes the target,
and replacements respect the original supplier and price filters. Saved
simulations retain these filters for subsequent replacements.
A saved simulation with articles but nothing to order cannot produce a supplier
order. It remains editable and marked upcoming until its Cameroon start date;
from that date it starts and is locked automatically. Sales count from the
later of its start date and its creation time, for its group only. Simulations
with quantities to order still start tracking only after their supplier order
is paid.
Opening a saved simulation restores its form, including its supplier, filters,
dates and tracking settings. Before locking, the owner can recalculate and save
the same simulation using current article prices; unchanged filters retain the
saved article selection. A linked unpaid order is synchronized. Changing the
order's supplier is only possible before receipt. Selecting all suppliers keeps
the order's supplier and includes only its articles in the order. Locked forms
are read-only. Missing historical settings are identified rather than guessed.
When creating a supplier sub-order, the app saves the request on the current
device before sending it. If the response is lost, reopen the action and resume
the same request instead of creating a second transfer. This recovery is scoped
to the signed-in user and device.
Multiple objectives can be followed simultaneously. A simulation is upcoming
before its start, in progress from its start, failed after its deadline if its
target is not met, or successful (late if reached after the first deadline).
Relaunching extends the same simulation, keeping sales since its start and the
original deadline for determining whether success is late.
Only one saved simulation report can be open at a time: use its eye button
again to close it before opening another. Unsaved line edits require confirmation
before the report closes.

The manager dashboard's recent-sales list scrolls and shows article photos.
Daily sales and expenses use the group recorded when the operation was made,
even if the employee later changes groups. Existing sales keep their recorded
group; older direct sales without a recorded group and existing expenses are
assigned to group A. New operations without a group are excluded.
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
Each sales order can have one associated PDF, JPEG or PNG document, classified
as a payment proof, invoice, delivery note, quotation or other document. Import
is disabled while a document exists; only the owner can delete it. Existing
payment proofs remain available as payment-proof documents.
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
The interface calls saved drafts "catalogues" and shares the current primary
catalogue photo of each included article with its barcode, or a text summary
when no photo is available. Previously marked photos can be imported with
employee confirmation when a proposed photo was saved in the draft.
With `BROUILLONS_VENTE` and
`RECONNAISSANCE_PHOTO` enabled at build time, an imported photo is compared
locally with catalogue images. The employee must confirm a suggested article or
choose manually; these suggestions are not calibrated and cannot reliably
identify an unknown article. Photos of articles absent from the catalogue are
not matched. Images are processed on the device; catalogue image downloads
still require network access. The submitted order detail can display the
proposed and confirmed photos from private storage.
Client photos associated with an advertisement are preserved separately from
unmatched photos. A catalogue can show several confirmed photos per article
using “Photos associé”. When creating a catalogue from an advertisement, its
photos are copied into the catalogue's private storage; if copying fails, the
source references remain in the saved catalogue so its creator can retry.
Unmatched items remain separate and may be ignored only when explicitly allowed.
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
exist; the icon has no count when there are none. Owners, managers and sellers
can also open their own catalogues from "Mes catalogues" in their menu.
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
