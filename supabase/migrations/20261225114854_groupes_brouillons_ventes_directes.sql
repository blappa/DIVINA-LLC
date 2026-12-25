create function app_private.verifier_groupe_operation_employe(p_employe_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_groupe_id uuid;
  v_actif boolean;
begin
  select e.groupe_id into v_groupe_id
  from public.employes as e
  where e.id = p_employe_id
  for share;

  if v_groupe_id is null then
    return;
  end if;

  select g.actif into v_actif
  from public.groupes as g
  where g.id = v_groupe_id
  for share;

  if not found then
    raise exception using errcode = '23503', message = 'Groupe introuvable';
  end if;
  if not v_actif then
    raise exception using errcode = '55000',
      message = 'Ce groupe est désactivé : nouvelle opération interdite';
  end if;
end
$function$;
revoke all on function app_private.verifier_groupe_operation_employe(uuid)
  from public, anon, authenticated;

create function app_private.verifier_groupe_brouillon_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_id() is distinct from new.cree_par then
    perform app_private.verifier_groupe_operation_employe(public.current_employe_id());
  end if;
  perform app_private.verifier_groupe_operation_employe(new.cree_par);
  return new;
end
$function$;
revoke all on function app_private.verifier_groupe_brouillon_vente()
  from public, anon, authenticated;

create trigger verifier_groupe_brouillon_vente
before insert on public.brouillons_vente
for each row execute function app_private.verifier_groupe_brouillon_vente();

create function app_private.verifier_groupe_vente_directe()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_id() is distinct from new.vendeuse_id then
    perform app_private.verifier_groupe_operation_employe(public.current_employe_id());
  end if;
  perform app_private.verifier_groupe_operation_employe(new.vendeuse_id);
  return new;
end
$function$;
revoke all on function app_private.verifier_groupe_vente_directe()
  from public, anon, authenticated;

create trigger verifier_groupe_vente_directe
before insert on public.ventes
for each row
when (new.commande_vente_id is null)
execute function app_private.verifier_groupe_vente_directe();