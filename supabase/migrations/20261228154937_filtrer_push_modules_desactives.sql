create or replace function public.reserver_envois_push(p_limite integer default 50)
returns table (
  id uuid,
  verrou uuid,
  jeton text,
  type text,
  element_id uuid,
  evenement_id uuid,
  alerte text,
  ttl integer
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_limite is null or p_limite not between 1 and 100 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  delete from app_private.envois_push as q
  where q.id in (
    select ancien.id
    from app_private.envois_push as ancien
    where ancien.envoye_le is null
      and (
        ancien.expiration_le < now() - interval '1 day'
        or not app_private.notification_cible_active(
          ancien.type, ancien.element_id
        )
      )
    order by ancien.disponible_le
    limit 500
  );
  return query
  with candidats as (
    select q.id
    from app_private.envois_push as q
    join app_private.appareils_push as a on a.id = q.appareil_id
    join public.employes as e on e.id = a.employe_id
    left join app_private.droits_modules as dm on dm.employe_id = e.id
    left join public.immobilier_acces_proprietaires as ia on ia.proprietaire_id = e.id
    where q.envoye_le is null
      and q.disponible_le <= now()
      and q.expiration_le > now()
      and q.tentative < 12
      and e.actif
      and e.auth_user_id = a.auth_user_id
      and case when e.role in ('PROPRIETAIRE', 'GESTIONNAIRE') then
        case when q.type like 'immobilier%' then
          case when e.role = 'PROPRIETAIRE' then coalesce(ia.actif, false)
            else coalesce(dm.immobilier_gestionnaire, false) end
        else coalesce(dm.commerce, true) end
      else true end
      and app_private.notification_cible_active(q.type, q.element_id)
    order by q.disponible_le, q.id
    for update of q skip locked
    limit p_limite
  ), reserves as (
    update app_private.envois_push as q
    set verrou = gen_random_uuid(),
        disponible_le = now() + interval '2 minutes',
        tentative = q.tentative + 1
    from candidats as c
    where q.id = c.id
    returning q.id, q.verrou, q.appareil_id, q.type, q.element_id,
      q.evenement_id, q.alerte, q.expiration_le
  )
  select r.id, r.verrou, a.jeton, r.type, r.element_id, r.evenement_id,
    r.alerte,
    greatest(
      0,
      least(3600, extract(epoch from (r.expiration_le - now()))::integer)
    )
  from reserves as r
  join app_private.appareils_push as a on a.id = r.appareil_id;
end
$function$;
revoke all on function public.reserver_envois_push(integer)
  from public, anon, authenticated;
