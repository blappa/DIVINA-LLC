create or replace function public.enregistrer_notification_objectif(
  p_objectif_id uuid,
  p_type text,
  p_message text,
  p_periode date
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
set timezone = 'Africa/Douala'
as $function$
declare
  v_objectif public.objectifs_ca%rowtype;
  v_inseree integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_type not in ('RETARD', 'BON_RYTHME', '90_POURCENT', 'ATTEINT', 'BILAN')
    or nullif(btrim(p_message), '') is null
    or p_periode is null then
    raise exception using errcode = '22023', message = 'Notification invalide';
  end if;

  select o.* into v_objectif
  from public.objectifs_ca as o
  where o.id = p_objectif_id
  for update;
  if v_objectif.id is null then
    raise exception using errcode = 'P0002', message = 'Objectif introuvable';
  end if;

  if not exists (
    select 1
    from public.simulations_objectif s
    where s.objectif_id = p_objectif_id
      and s.archive_le is null
      and s.supprime_le is null
  ) then
    if p_type = 'BILAN' and current_date >= v_objectif.fin then
      update public.objectifs_ca
      set statut = 'TERMINE'
      where id = p_objectif_id and statut = 'ACTIF';
    end if;
    return false;
  end if;

  insert into public.notifications_objectif (
    objectif_id, type, message, periode
  )
  values (p_objectif_id, p_type, btrim(p_message), p_periode)
  on conflict (objectif_id, type, periode) do nothing;
  get diagnostics v_inseree = row_count;

  if p_type = 'BILAN' and current_date >= v_objectif.fin then
    update public.objectifs_ca
    set statut = 'TERMINE'
    where id = p_objectif_id and statut = 'ACTIF';
  end if;
  return v_inseree = 1;
end
$function$;