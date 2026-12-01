alter table public.employes
  drop constraint if exists employes_role_check;

alter table public.employes
  add constraint employes_role_check
  check (role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'));