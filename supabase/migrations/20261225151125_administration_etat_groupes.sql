create function public.definir_groupe_actif(p_id uuid, p_actif boolean)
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
  if p_id is null or p_actif is null then
    raise exception using errcode = '22023', message = 'État du groupe invalide';
  end if;
  update public.groupes
  set actif = p_actif, updated_at = now()
  where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Groupe introuvable';
  end if;
end
$function$;
revoke all on function public.definir_groupe_actif(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_actif(uuid, boolean)
  to authenticated;