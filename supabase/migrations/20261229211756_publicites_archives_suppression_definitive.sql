-- Keep affiliate and payout history while allowing the archived ad itself to be deleted.
alter table app_private.demandes_publicitaires
  drop constraint if exists demandes_publicitaires_publicite_id_fkey;
alter table app_private.demandes_publicitaires
  alter column publicite_id drop not null;
alter table app_private.demandes_publicitaires
  add constraint demandes_publicitaires_publicite_id_fkey
  foreign key (publicite_id)
  references app_private.publicites_recus(publicite_id) on delete set null;
alter table app_private.invitations_affiliation_publicite
  drop constraint if exists invitations_affiliation_publicite_publicite_id_fkey;
alter table app_private.invitations_affiliation_publicite
  alter column publicite_id drop not null;
alter table app_private.invitations_affiliation_publicite
  add constraint invitations_affiliation_publicite_publicite_id_fkey
  foreign key (publicite_id) references public.publicites(id) on delete set null;

alter table app_private.affiliations_publicites
  drop constraint if exists affiliations_publicites_publicite_id_fkey;
alter table app_private.affiliations_publicites
  alter column publicite_id drop not null;
alter table app_private.affiliations_publicites
  add constraint affiliations_publicites_publicite_id_fkey
  foreign key (publicite_id) references public.publicites(id) on delete set null;
create or replace function public.publicite_suppression_autorisee(
  p_publicite_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_publicite public.publicites%rowtype;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif
  ) then
    raise exception using errcode = '42501', message = 'Employe actif requis.';
  end if;
  select * into v_publicite from public.publicites p
  where p.id = p_publicite_id
    and app_private.groupe_publicite_accessible(p.groupe_id);
  if not found or not (
    v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
    or (v_role = 'GESTIONNAIRE' and v_publicite.cree_par = v_employe)
  ) then
    raise exception using errcode = '42501', message = 'Publicite inaccessible.';
  end if;
  return v_publicite.archive is true;
end
$function$;
revoke all on function public.publicite_suppression_autorisee(uuid)
  from public, anon, authenticated;
grant execute on function public.publicite_suppression_autorisee(uuid)
  to authenticated;

create or replace function public.supprimer_publicite_archivee(
  p_publicite_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not public.publicite_suppression_autorisee(p_publicite_id) then
    raise exception using errcode = '55000',
      message = 'Cette publicite doit etre archivee avant suppression.';
  end if;
  delete from public.publicites where id = p_publicite_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Publicite introuvable.';
  end if;
end
$function$;
revoke all on function public.supprimer_publicite_archivee(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_publicite_archivee(uuid)
  to authenticated;

create or replace function app_private.proteger_suppression_publicite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.archive is not true then
    raise exception using errcode = '55000',
      message = 'Archivez d abord cette publicite avant de la supprimer.';
  end if;
  update app_private.invitations_affiliation_publicite
  set utilise_le = coalesce(utilise_le, now())
  where publicite_id = old.id;
  update app_private.affiliations_publicites
  set actif = false
  where publicite_id = old.id;
  delete from app_private.publicites_recus r
  where r.publicite_id = old.id;
  return old;
end
$function$;
revoke all on function app_private.proteger_suppression_publicite()
  from public, anon, authenticated;
