alter table public.simulations_objectif
  add column if not exists archive_le timestamptz,
  add column if not exists supprime_le timestamptz;
delete from public.simulations_objectif
where archive_le is not null or supprime_le is not null;
create or replace function app_private.supprimer_simulation_archivee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (old.archive_le is null and new.archive_le is not null)
    or (old.supprime_le is null and new.supprime_le is not null) then
    delete from public.simulations_objectif
    where id = new.id;
  end if;
  return new;
end
$function$;
revoke all on function app_private.supprimer_simulation_archivee()
  from public, anon, authenticated;
drop trigger if exists supprimer_simulation_archivee
  on public.simulations_objectif;
create trigger supprimer_simulation_archivee
after update of archive_le, supprime_le on public.simulations_objectif
for each row execute function app_private.supprimer_simulation_archivee();
delete from app_private.envois_push as p
using public.notifications_approvisionnement as n,
  public.demandes_approvisionnement as d
where p.type = 'approvisionnement'
  and p.evenement_id = n.id
  and n.demande_id = d.id
  and d.archive_le is not null;
delete from public.notifications_approvisionnement as n
using public.demandes_approvisionnement as d
where n.demande_id = d.id
  and d.archive_le is not null;
create or replace function app_private.garder_notification_approvisionnement_active()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not exists (
    select 1
    from public.demandes_approvisionnement as d
    where d.id = new.demande_id
      and d.archive_le is null
  ) then
    return null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.garder_notification_approvisionnement_active()
  from public, anon, authenticated;
drop trigger if exists garder_notification_approvisionnement_active
  on public.notifications_approvisionnement;
create trigger garder_notification_approvisionnement_active
before insert on public.notifications_approvisionnement
for each row execute function app_private.garder_notification_approvisionnement_active();
create or replace function app_private.purger_notifications_approvisionnement_archivees()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.archive_le is null and new.archive_le is not null then
    delete from app_private.envois_push as p
    where p.type = 'approvisionnement'
      and p.evenement_id in (
        select n.id
        from public.notifications_approvisionnement as n
        where n.demande_id = new.id
      );
    delete from public.notifications_approvisionnement
    where demande_id = new.id;
  end if;
  return new;
end
$function$;
revoke all on function app_private.purger_notifications_approvisionnement_archivees()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_approvisionnement_archivees
  on public.demandes_approvisionnement;
create trigger purger_notifications_approvisionnement_archivees
after update of archive_le on public.demandes_approvisionnement
for each row execute function app_private.purger_notifications_approvisionnement_archivees();
create or replace function public.get_notifications_approvisionnement()
returns table (
  id uuid,
  demande_id uuid,
  message text,
  notifie_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select n.id, n.demande_id, n.message, n.notifie_le
  from public.notifications_approvisionnement as n
  join public.demandes_approvisionnement as d on d.id = n.demande_id
  where n.employe_id = public.current_employe_id()
    and n.lue_le is null
    and d.archive_le is null
  order by n.created_at
$function$;
revoke all on function public.get_notifications_approvisionnement()
  from public, anon, authenticated;
grant execute on function public.get_notifications_approvisionnement()
  to authenticated;
notify pgrst, 'reload schema';
