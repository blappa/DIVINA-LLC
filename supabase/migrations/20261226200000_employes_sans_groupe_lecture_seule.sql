alter table public.employes
  add column if not exists lecture_seule boolean not null default false;

create or replace function app_private.marquer_employe_lecture_seule()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT'
    or new.role is distinct from old.role
    or new.groupe_id is distinct from old.groupe_id then
    new.lecture_seule :=
      new.role <> 'ADMINISTRATEUR' and new.groupe_id is null;
  end if;
  return new;
end
$function$;

drop trigger if exists employes_lecture_seule_sans_groupe on public.employes;
create trigger employes_lecture_seule_sans_groupe
before insert or update of role, groupe_id on public.employes
for each row execute function app_private.marquer_employe_lecture_seule();

create or replace function public.current_employe_role()
returns text
language sql
security definer
set search_path = 'public'
as $function$
  select case when e.lecture_seule then 'LECTURE_SEULE' else e.role end
  from employes e
  where e.auth_user_id = auth.uid()
  limit 1;
$function$;

notify pgrst, 'reload schema';
