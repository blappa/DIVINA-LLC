create table public.format_etiquettes (
  id boolean primary key default true check (id),
  largeur_mm numeric,
  hauteur_mm numeric,
  constraint dimensions_etiquette_valides check (
    (largeur_mm is null and hauteur_mm is null)
    or (
      largeur_mm is not null and hauteur_mm is not null
      and largeur_mm > 2 and largeur_mm < 'Infinity'::numeric
      and hauteur_mm > 2 and hauteur_mm < 'Infinity'::numeric
    )
  )
);

insert into public.format_etiquettes (id) values (true);

alter table public.format_etiquettes enable row level security;
revoke all on public.format_etiquettes from public, anon, authenticated;
grant select, update on public.format_etiquettes to authenticated;

create policy "Employes actifs peuvent lire le format des etiquettes"
  on public.format_etiquettes for select to authenticated
  using ((select public.current_employe_role()) in
    ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'));

create policy "Proprietaire peut modifier le format des etiquettes"
  on public.format_etiquettes for update to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE')
  with check ((select public.current_employe_role()) = 'PROPRIETAIRE');