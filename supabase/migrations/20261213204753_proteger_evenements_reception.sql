alter table public.evenements_reception_fournisseur
  drop constraint evenements_reception_fournisseur_commande_id_fkey,
  drop constraint evenements_reception_fournisseur_pkey,
  alter column commande_id drop not null,
  add column id uuid not null default gen_random_uuid(),
  add constraint evenements_reception_fournisseur_pkey primary key (id),
  add constraint evenements_reception_fournisseur_commande_id_key unique (commande_id),
  add constraint evenements_reception_fournisseur_commande_id_fkey
    foreign key (commande_id) references public.commandes_fournisseurs(id) on delete set null;

drop policy reception_evenements_lecture on public.evenements_reception_fournisseur;
create policy reception_evenements_lecture on public.evenements_reception_fournisseur
for select to authenticated
using (
  case when commande_id is not null
    and (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE')
    then public.verifier_acces_reception_fournisseur(commande_id)
    else false
  end
);