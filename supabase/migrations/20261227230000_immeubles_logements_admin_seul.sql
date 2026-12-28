-- La création des immeubles et logements est réservée à l’administrateur.
-- Les propriétaires et gestionnaires conservent la lecture de leur groupe.
drop policy if exists immobilier_immeubles_insert
  on public.immobilier_immeubles;
create policy immobilier_immeubles_insert
  on public.immobilier_immeubles for insert to authenticated
  with check ((select app_private.est_administrateur_actif()));

drop policy if exists immobilier_logements_insert
  on public.immobilier_logements;
create policy immobilier_logements_insert
  on public.immobilier_logements for insert to authenticated
  with check ((select app_private.est_administrateur_actif()));
