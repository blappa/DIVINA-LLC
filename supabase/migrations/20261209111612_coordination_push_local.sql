create function public.notification_couverte_par_push(
  p_jeton text, p_evenement uuid, p_type text
)
returns boolean language plpgsql stable security definer set search_path = ''
as $$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_jeton is null or p_evenement is null or p_type is null then
    raise exception using errcode = '22023', message = 'Notification invalide';
  end if;
  return exists (
    select 1
    from app_private.envois_push q
    join app_private.appareils_push a on a.id = q.appareil_id
    join public.employes e on e.id = a.employe_id
    where a.jeton = p_jeton
      and a.auth_user_id = auth.uid()
      and a.employe_id = v_employe
      and e.actif and e.auth_user_id = auth.uid()
      and q.evenement_id = p_evenement and q.type = p_type
      and (q.envoye_le is not null or q.expiration_le > now())
  );
end
$$;

revoke all on function public.notification_couverte_par_push(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.notification_couverte_par_push(text, uuid, text)
  to authenticated;