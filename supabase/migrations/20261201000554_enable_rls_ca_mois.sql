drop policy if exists "Public access ca_mois" on public.ca_mois;

alter table public.ca_mois enable row level security;

revoke all on public.ca_mois from public, anon, authenticated;