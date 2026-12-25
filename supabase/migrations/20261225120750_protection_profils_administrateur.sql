create function app_private.proteger_gestion_profils()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role_base text := pg_catalog.current_setting('role', true);
  v_groupe_proprietaire uuid;
  v_administrateur boolean := false;
begin
  if auth.uid() is not null then
    perform 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.role = 'ADMINISTRATEUR' and e.actif is true
    for share;
    v_administrateur := found;
  end if;

  if v_role_base = 'service_role'
    or (auth.uid() is null
      and session_user in ('postgres', 'supabase_admin', 'service_role')
      and v_role_base in ('none', session_user))
    or v_administrateur then
    if tg_op = 'DELETE' then return old; end if;
    if new.role = 'ADMINISTRATEUR' and new.groupe_id is not null then
      raise exception using errcode = '23514',
        message = 'Un administrateur ne peut appartenir à un groupe';
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' and old.role in ('GESTIONNAIRE', 'VENDEUR', 'LIVREUR')
    and (to_jsonb(new) - 'actif') = (to_jsonb(old) - 'actif') then
    select e.groupe_id into v_groupe_proprietaire
    from public.employes e
    where e.auth_user_id = auth.uid()
      and e.role = 'PROPRIETAIRE' and e.actif is true
    for share;
    if v_groupe_proprietaire is not null
      and v_groupe_proprietaire = old.groupe_id then
      return new;
    end if;
  end if;

  raise exception using errcode = '42501',
    message = 'Gestion du profil réservée à l’administrateur actif';
end
$function$;
revoke all on function app_private.proteger_gestion_profils()
  from public, anon, authenticated;

create trigger proteger_gestion_profils
before insert or update or delete on public.employes
for each row execute function app_private.proteger_gestion_profils();

create policy employes_lecture_administrateur on public.employes
for select to authenticated
using ((select app_private.est_administrateur_actif()));

create policy employes_modification_administrateur on public.employes
for update to authenticated
using ((select app_private.est_administrateur_actif()))
with check ((select app_private.est_administrateur_actif()));

create or replace function public.definir_groupe_employe(
  p_employe_id uuid, p_groupe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501',
      message = 'Gestion des profils réservée à l’administrateur actif';
  end if;
  select role into v_role
  from public.employes where id = p_employe_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
  if (v_role = 'ADMINISTRATEUR') <> (p_groupe_id is null) then
    raise exception using errcode = '22023',
      message = 'Un groupe est obligatoire, sauf pour un administrateur';
  end if;
  update public.employes set groupe_id = p_groupe_id where id = p_employe_id;
end
$function$;

create or replace function public.modifier_employe_et_groupe(
  p_employe_id uuid, p_prenom text, p_nom text, p_role text,
  p_actif boolean, p_date_entree date, p_groupe_id uuid
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501',
      message = 'Gestion des profils réservée à l’administrateur actif';
  end if;
  if p_role is null or p_role not in (
    'ADMINISTRATEUR', 'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'
  ) or (p_role = 'ADMINISTRATEUR') <> (p_groupe_id is null) then
    raise exception using errcode = '22023',
      message = 'Rôle ou groupe invalide';
  end if;
  update public.employes
  set prenom = p_prenom, nom = p_nom, role = p_role, actif = p_actif,
      date_entree = p_date_entree, groupe_id = p_groupe_id
  where id = p_employe_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
end
$function$;

revoke all on function public.definir_groupe_employe(uuid, uuid),
  public.modifier_employe_et_groupe(uuid, text, text, text, boolean, date, uuid)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_employe(uuid, uuid),
  public.modifier_employe_et_groupe(uuid, text, text, text, boolean, date, uuid)
  to authenticated;