-- The original group migration is out of order on production and its older
-- function/policy definitions would overwrite newer migrations. Reconcile
-- only the data and constraint it uniquely contributes.
update public.commandes_fournisseurs as c
set groupe_id = s.groupe_id
from public.simulations_objectif as s
where c.simulation_id = s.id
  and c.groupe_id is null
  and s.groupe_id is not null;

do $migration$
begin
  if not exists (
    select 1
    from pg_catalog.pg_constraint
    where conrelid = 'public.commandes_fournisseurs'::regclass
      and conname = 'commandes_fournisseurs_groupe_obligatoire'
  ) then
    alter table public.commandes_fournisseurs
      add constraint commandes_fournisseurs_groupe_obligatoire
      check (
        groupe_id is not null
        or created_at < timestamptz '2026-12-13 00:00:00+01'
      );
  end if;
end
$migration$;