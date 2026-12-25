alter table public.publicites
  add column groupe_id uuid references public.groupes(id) on delete restrict;

update public.publicites p
set groupe_id = coalesce(
  (select e.groupe_id from public.employes e where e.id = p.cree_par),
  (select e.groupe_id from public.employes e where e.id = p.assigned_to)
);

create index publicites_groupe_id_idx on public.publicites(groupe_id);

create function app_private.groupe_publicite_accessible(p_groupe_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and (e.role = 'ADMINISTRATEUR'
        or (e.groupe_id is not null and e.groupe_id = p_groupe_id))
  )
$function$;
revoke all on function app_private.groupe_publicite_accessible(uuid)
  from public, anon, authenticated;
grant execute on function app_private.groupe_publicite_accessible(uuid) to authenticated;

create function app_private.affecter_groupe_publicite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe_createur uuid;
begin
  if tg_op = 'UPDATE' then
    if new.groupe_id is distinct from old.groupe_id then
      raise exception using errcode = '42501',
        message = 'Le groupe de la publicité ne peut pas être modifié.';
    end if;
    return new;
  end if;
  select e.groupe_id into v_groupe_createur
  from public.employes e where e.id = new.cree_par;
  new.groupe_id := coalesce(new.groupe_id, v_groupe_createur);
  if new.groupe_id is null then
    raise exception using errcode = '23502',
      message = 'Un groupe est requis pour créer une publicité.';
  end if;
  if not app_private.est_administrateur_actif()
     and new.groupe_id is distinct from v_groupe_createur then
    raise exception using errcode = '42501', message = 'Groupe non autorisé.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.affecter_groupe_publicite()
  from public, anon, authenticated;
create trigger affecter_groupe_publicite
before insert or update of groupe_id on public.publicites
for each row execute function app_private.affecter_groupe_publicite();

create function app_private.verifier_affectation_publicite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.assigned_to is null then return new; end if;
  if tg_op = 'UPDATE' and new.assigned_to is not distinct from old.assigned_to then
    return new;
  end if;
  if not exists (
    select 1 from public.employes e
    where e.id = new.assigned_to and e.role = 'GESTIONNAIRE'
      and e.actif is true and e.groupe_id = new.groupe_id
  ) then
    raise exception using errcode = '22023',
      message = 'Sélectionnez un gestionnaire actif du même groupe.';
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(new.groupe_id);
  return new;
end
$function$;
revoke all on function app_private.verifier_affectation_publicite()
  from public, anon, authenticated;
create trigger verifier_affectation_publicite
before insert or update of assigned_to on public.publicites
for each row execute function app_private.verifier_affectation_publicite();

create policy publicites_isolation_groupe on public.publicites
as restrictive for all to authenticated
using (
  app_private.groupe_publicite_accessible(groupe_id)
)
with check (
  app_private.groupe_publicite_accessible(groupe_id)
);

create policy publicites_administrateur on public.publicites
for all to authenticated
using ((select app_private.est_administrateur_actif()))
with check ((select app_private.est_administrateur_actif()));

create policy publicite_articles_isolation_groupe on public.publicite_articles
as restrictive for all to authenticated
using (
  exists (select 1 from public.publicites p where p.id = publicite_id)
)
with check (
  exists (select 1 from public.publicites p where p.id = publicite_id)
);

create policy publicite_articles_administrateur on public.publicite_articles
for all to authenticated
using ((select app_private.est_administrateur_actif()))
with check ((select app_private.est_administrateur_actif()));

create or replace function public.assigner_publicite(
  p_publicite_id uuid, p_gestionnaire_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_publicite public.publicites%rowtype;
begin
  if auth.uid() is null or v_employe is null
     or coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
     or not exists (
       select 1 from public.employes e
       where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif
     ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  select * into v_publicite from public.publicites
  where id = p_publicite_id for update;
  if not found or (v_role <> 'ADMINISTRATEUR' and (
    app_private.mon_groupe() is null
    or v_publicite.groupe_id is distinct from app_private.mon_groupe()
  )) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  if p_gestionnaire_id is null or not exists (
    select 1 from public.employes e
    where e.id = p_gestionnaire_id and e.role = 'GESTIONNAIRE'
      and e.actif and e.groupe_id = v_publicite.groupe_id
  ) then
    raise exception using errcode = '22023',
      message = 'Sélectionnez un gestionnaire actif du même groupe.';
  end if;
  if v_publicite.assigned_to is distinct from p_gestionnaire_id then
    perform app_private.verifier_groupe_nouvelle_operation(v_publicite.groupe_id);
    update public.publicites
    set assigned_to = p_gestionnaire_id, updated_at = now()
    where id = p_publicite_id;
  end if;
end
$function$;

create or replace function public.desassigner_publicite(p_publicite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
     or coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
     or not exists (
       select 1 from public.employes e
       where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif
     ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  update public.publicites p set assigned_to = null, updated_at = now()
  where p.id = p_publicite_id and (
    v_role = 'ADMINISTRATEUR'
    or (app_private.mon_groupe() is not null
      and p.groupe_id = app_private.mon_groupe())
  );
  if not found then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
end
$function$;

create or replace function public.get_noms_gestionnaires_publicites()
returns table (publicite_id uuid, nom text, prenom text, createur_nom text, createur_prenom text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    or not exists (
      select 1 from public.employes e
      where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
    ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  return query
    select p.id, e.nom, e.prenom, c.nom, c.prenom
    from public.publicites p
    left join public.employes e on e.id = p.assigned_to
      and (v_role = 'ADMINISTRATEUR' or e.groupe_id = p.groupe_id)
    left join public.employes c on c.id = p.cree_par
      and (v_role = 'ADMINISTRATEUR' or c.groupe_id = p.groupe_id)
    where app_private.groupe_publicite_accessible(p.groupe_id)
      and (v_role in ('ADMINISTRATEUR', 'PROPRIETAIRE')
        or p.cree_par = v_employe or p.assigned_to = v_employe);
end
$function$;

create or replace function app_private.verifier_publicite_commande(p_publicite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if p_publicite_id is null then return; end if;
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
  ) or not exists (
    select 1 from public.publicites p where p.id = p_publicite_id
      and app_private.groupe_publicite_accessible(p.groupe_id)
      and (v_role in ('ADMINISTRATEUR', 'PROPRIETAIRE')
        or (v_role = 'GESTIONNAIRE'
          and (p.cree_par = v_employe or p.assigned_to = v_employe)))
  ) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
end
$function$;

revoke all on function public.assigner_publicite(uuid, uuid),
  public.desassigner_publicite(uuid), public.get_noms_gestionnaires_publicites()
  from public, anon, authenticated;
grant execute on function public.assigner_publicite(uuid, uuid),
  public.desassigner_publicite(uuid), public.get_noms_gestionnaires_publicites()
  to authenticated;
revoke all on function app_private.verifier_publicite_commande(uuid)
  from public, anon, authenticated;

notify pgrst, 'reload schema';