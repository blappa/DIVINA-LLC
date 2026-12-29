create or replace function app_private.preparer_alertes_action_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_groupe_id uuid;
begin
  if new.statut <> 'EN_ATTENTE_PROPRIETAIRE' then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if old.statut is not distinct from new.statut then
      return new;
    end if;
  end if;

  select coalesce(p.groupe_id, g.groupe_id) into v_groupe_id
  from public.employes p
  left join public.employes g on g.id = new.gestionnaire_id
  where p.id = new.proprietaire_id;

  insert into app_private.immobilier_alertes_actions(action_id, employe_id)
  select new.id, e.id
  from public.employes e
  where e.actif is true and (
    e.id in (new.proprietaire_id, new.gestionnaire_id)
    or e.role = 'ADMINISTRATEUR'
    or (v_groupe_id is not null and e.groupe_id = v_groupe_id)
  )
  on conflict (action_id, employe_id) do update
    set created_at = excluded.created_at, lue_le = null;
  return new;
end
$function$;
drop trigger if exists preparer_alertes_action_immobilier
  on public.immobilier_actions_gestionnaires;
create trigger preparer_alertes_action_immobilier
after insert or update of statut on public.immobilier_actions_gestionnaires
for each row execute function app_private.preparer_alertes_action_immobilier();

insert into app_private.immobilier_alertes_actions(action_id, employe_id)
select a.id, e.id
from public.immobilier_actions_gestionnaires a
join public.employes p on p.id = a.proprietaire_id
left join public.employes g on g.id = a.gestionnaire_id
join public.employes e on e.actif is true and (
  e.id in (a.proprietaire_id, a.gestionnaire_id)
  or e.role = 'ADMINISTRATEUR'
  or (
    coalesce(p.groupe_id, g.groupe_id) is not null
    and e.groupe_id = coalesce(p.groupe_id, g.groupe_id)
  )
)
where a.statut = 'EN_ATTENTE_PROPRIETAIRE'
on conflict (action_id, employe_id) do nothing;

create or replace function public.notifications_actions_immobilier()
returns table (
  id uuid, action_id uuid, destinataire_id uuid, role_destinataire text,
  titre text, message text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.id, e.id, e.role,
    case when a.type_action like 'CONTRAT_%' then
        case a.statut when 'VALIDEE' then 'Contrat validé'
          else 'Contrat rejeté' end
      when a.statut = 'VALIDEE' then 'Demande immobilière validée'
      else 'Demande immobilière rejetée' end,
    a.titre || case a.statut when 'VALIDEE'
      then ' : contrat validé.'
      else ' : contrat rejeté. ' || coalesce(a.motif_refus, '') end,
    al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null
    and a.statut in ('VALIDEE','REFUSEE')
  union all
  select a.id, a.id, e.id, e.role,
    case when a.type_action like 'CONTRAT_%'
      then 'Contrat à valider' else 'Action immobilière à valider' end,
    a.titre || ' · ' || a.details,
    al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  order by 7 desc
$function$;
revoke all on function public.notifications_actions_immobilier()
  from public, anon, authenticated;
grant execute on function public.notifications_actions_immobilier()
  to authenticated;

create or replace function public.lister_annonces_immobilier(p_proprietaire_id uuid)
returns table (
  id uuid, proprietaire_id uuid, categorie text, libelle text,
  description text, document_path text, cree_par uuid,
  created_at timestamptz, lue boolean, peut_marquer boolean
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe_id is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier refusé.';
  end if;
  return query
  select a.id, a.proprietaire_id, a.categorie, a.libelle,
    a.description, a.document_path, a.cree_par, a.created_at,
    (r.annonce_id is not null), true
  from public.immobilier_annonces a
  left join app_private.immobilier_annonces_lectures r
    on r.annonce_id = a.id and r.employe_id = v_employe_id
  where a.proprietaire_id = p_proprietaire_id
  order by a.created_at desc, a.id desc;
end
$function$;
revoke all on function public.lister_annonces_immobilier(uuid)
  from public, anon;
grant execute on function public.lister_annonces_immobilier(uuid)
  to authenticated;

create or replace function public.lire_annonce_immobilier(p_annonce_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_proprietaire_id uuid;
  v_employe_id uuid := public.current_employe_id();
begin
  select a.proprietaire_id into v_proprietaire_id
  from public.immobilier_annonces a
  where a.id = p_annonce_id;
  if auth.uid() is null or v_employe_id is null
    or v_proprietaire_id is null
    or not app_private.immobilier_autorise_proprietaire(v_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier refusé.';
  end if;
  insert into app_private.immobilier_annonces_lectures(
    annonce_id, employe_id, lue_le
  ) values (p_annonce_id, v_employe_id, now())
  on conflict (annonce_id, employe_id) do update
    set lue_le = excluded.lue_le;
end
$function$;
revoke all on function public.lire_annonce_immobilier(uuid)
  from public, anon;
grant execute on function public.lire_annonce_immobilier(uuid)
  to authenticated;

notify pgrst, 'reload schema';
