alter table public.groupes
  add column actif boolean not null default true;

create function app_private.verifier_affectation_groupe_actif()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actif boolean;
begin
  if new.groupe_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.groupe_id is not distinct from old.groupe_id then
    return new;
  end if;

  select g.actif into v_actif
  from public.groupes as g
  where g.id = new.groupe_id
  for share;

  if not found then
    raise exception using errcode = '23503', message = 'Groupe introuvable';
  end if;
  if not v_actif then
    raise exception using errcode = '55000',
      message = 'Ce groupe est désactivé : affectation impossible';
  end if;
  return new;
end
$function$;

revoke all on function app_private.verifier_affectation_groupe_actif()
  from public, anon, authenticated;

create trigger verifier_affectation_groupe_actif
  before insert or update of groupe_id on public.employes
  for each row execute function app_private.verifier_affectation_groupe_actif();