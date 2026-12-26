-- Preserve the employee's previous group on any legacy sale that still lacks
-- a group snapshot before the employee is moved to another group.
create or replace function app_private.conserver_groupe_historique_ventes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.groupe_id is null or new.groupe_id is not distinct from old.groupe_id then
    return new;
  end if;

  update public.commandes_vente c
  set groupe_id = old.groupe_id
  where c.groupe_id is null
    and not app_private.commande_vente_est_archivee(
      c.archive_le, c.archive_restauree_le, c.cree_le
    )
    and (
      c.cree_par = old.id
      or c.assigne_a = old.id
      or exists (
        select 1
        from public.commandes_vente_assignees a
        where a.commande_id = c.id and a.employe_id = old.id
      )
    );

  update app_private.dashboard_ventes_groupes vg
  set groupe_id = old.groupe_id
  from public.ventes v
  join public.commandes_vente c on c.id = v.commande_vente_id
  where vg.vente_id = v.id
    and vg.groupe_id is null
    and (
      c.cree_par = old.id
      or c.assigne_a = old.id
      or exists (
        select 1
        from public.commandes_vente_assignees a
        where a.commande_id = c.id and a.employe_id = old.id
      )
    );

  return new;
end
$function$;

revoke all on function app_private.conserver_groupe_historique_ventes()
  from public, anon, authenticated;

create trigger conserver_groupe_historique_ventes
before update of groupe_id on public.employes
for each row execute function app_private.conserver_groupe_historique_ventes();
