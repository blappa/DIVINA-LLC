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

The `create-employee` Edge Function checks the caller's active owner profile
before inviting a user. Sales are recorded by a database function that checks
stock and writes the sale atomically. RLS restricts reads and writes according
to employee role.

On Android and iOS, employees can opt in to fingerprint or face sign-in after a
successful password login. Credentials are stored in the device's encrypted
secure storage and are only used after the device biometric prompt succeeds.
Web sign-in continues to use email and password.
