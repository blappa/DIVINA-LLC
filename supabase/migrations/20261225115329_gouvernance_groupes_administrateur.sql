create function app_private.est_administrateur_actif()
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.role = 'ADMINISTRATEUR' and e.actif is true
  )
$function$;
revoke all on function app_private.est_administrateur_actif()
  from public, anon, authenticated;
grant execute on function app_private.est_administrateur_actif() to authenticated;

create policy groupes_lecture_administrateur on public.groupes
for select to authenticated
using ((select app_private.est_administrateur_actif()));

create or replace function public.creer_groupe(p_label text, p_description text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
  v_id uuid;
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501',
      message = 'Gestion des groupes réservée à l’administrateur actif';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Libellé ou description invalide';
  end if;
  insert into public.groupes(label, description) values (v_label, v_description)
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Ce groupe existe déjà';
end
$function$;

create or replace function public.modifier_groupe(
  p_id uuid, p_label text, p_description text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501',
      message = 'Gestion des groupes réservée à l’administrateur actif';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Libellé ou description invalide';
  end if;
  update public.groupes
  set label = v_label, description = v_description, updated_at = now()
  where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Groupe introuvable';
  end if;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Ce groupe existe déjà';
end
$function$;

create or replace function public.supprimer_groupe(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501',
      message = 'Gestion des groupes réservée à l’administrateur actif';
  end if;
  raise exception using errcode = '55000',
    message = 'La suppression définitive des groupes est interdite';
end
$function$;

revoke all on function public.creer_groupe(text, text),
  public.modifier_groupe(uuid, text, text), public.supprimer_groupe(uuid)
  from public, anon, authenticated;
grant execute on function public.creer_groupe(text, text),
  public.modifier_groupe(uuid, text, text), public.supprimer_groupe(uuid)
  to authenticated;

create function app_private.auditer_groupe_global()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' then
    perform app_private.enregistrer_audit_global(
      'GROUPE_CREE', 'GROUPE', new.id, null,
      jsonb_build_object('label', new.label, 'description', new.description, 'actif', new.actif)
    );
  else
    if (old.label, old.description) is distinct from (new.label, new.description) then
      perform app_private.enregistrer_audit_global(
        'GROUPE_MODIFIE', 'GROUPE', new.id,
        jsonb_build_object('label', old.label, 'description', old.description),
        jsonb_build_object('label', new.label, 'description', new.description)
      );
    end if;
    if old.actif is distinct from new.actif then
      perform app_private.enregistrer_audit_global(
        case when new.actif then 'GROUPE_REACTIVE' else 'GROUPE_DESACTIVE' end,
        'GROUPE', new.id,
        jsonb_build_object('label', old.label, 'actif', old.actif),
        jsonb_build_object('label', new.label, 'actif', new.actif)
      );
    end if;
  end if;
  return null;
end
$function$;
revoke all on function app_private.auditer_groupe_global()
  from public, anon, authenticated;

create trigger auditer_groupe_global
after insert or update of label, description, actif on public.groupes
for each row execute function app_private.auditer_groupe_global();