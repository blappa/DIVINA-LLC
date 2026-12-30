create table app_private.immobilier_alertes_recus (
  recu_id uuid not null references public.immobilier_recus(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  created_at timestamptz not null default now(),
  lue_le timestamptz,
  primary key (recu_id, employe_id)
);
alter table app_private.immobilier_alertes_recus enable row level security;
revoke all on app_private.immobilier_alertes_recus
  from public, anon, authenticated;

create function app_private.preparer_alertes_recu_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.statut <> 'EN_ATTENTE_PROPRIETAIRE' then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.statut is not distinct from new.statut then
    return new;
  end if;

  insert into app_private.immobilier_alertes_recus(recu_id, employe_id)
  select new.id, e.id
  from public.employes e
  where e.actif is true
    and (e.id = new.proprietaire_id or e.role = 'ADMINISTRATEUR')
  on conflict (recu_id, employe_id) do update
    set created_at = excluded.created_at, lue_le = null;
  return new;
end
$function$;
revoke all on function app_private.preparer_alertes_recu_immobilier()
  from public, anon, authenticated;
create trigger preparer_alertes_recu_immobilier
after insert or update of statut on public.immobilier_recus
for each row execute function app_private.preparer_alertes_recu_immobilier();

insert into app_private.immobilier_alertes_recus(recu_id, employe_id)
select r.id, e.id
from public.immobilier_recus r
join public.employes e on e.actif is true
  and (e.id = r.proprietaire_id or e.role = 'ADMINISTRATEUR')
where r.statut = 'EN_ATTENTE_PROPRIETAIRE'
on conflict (recu_id, employe_id) do nothing;

create or replace function public.notifications_actions_immobilier()
returns table (
  id uuid, action_id uuid, destinataire_id uuid, role_destinataire text,
  titre text, message text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.id, e.id, e.role,
    case when a.type_action like 'CONTRAT_%' then
        case a.statut when 'VALIDEE' then 'Contrat valide'
          else 'Contrat rejete' end
      when a.statut = 'VALIDEE' then 'Demande immobiliere validee'
      else 'Demande immobiliere rejetee' end,
    a.titre || case a.statut when 'VALIDEE'
      then ' : contrat valide.'
      else ' : contrat rejete. ' || coalesce(a.motif_refus, '') end,
    al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null
    and a.statut in ('VALIDEE','REFUSEE')
  union all
  select a.id, a.id, a.proprietaire_id, 'PROPRIETAIRE',
    'Action immobiliere a valider', a.titre || ' - ' || a.details, a.soumise_le
  from public.immobilier_actions_gestionnaires a
  where public.current_employe_role() = 'PROPRIETAIRE'
    and a.proprietaire_id = public.current_employe_id()
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE' and a.notifie_le is null
  union all
  select a.id, a.id, e.id, 'ADMINISTRATEUR',
    'Action immobiliere a valider', a.titre || ' - ' || a.details, al.created_at
  from app_private.immobilier_alertes_actions al
  join public.immobilier_actions_gestionnaires a on a.id = al.action_id
  join public.employes e on e.id = al.employe_id
  where e.id = public.current_employe_id()
    and e.role = 'ADMINISTRATEUR'
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
    and al.lue_le is null
  union all
  select r.id, r.id, e.id, e.role, 'Reçu à valider',
    format('Recu %s - %s - %s', r.reference, l.prenom || ' ' || l.nom,
      r.description), al.created_at
  from app_private.immobilier_alertes_recus al
  join public.immobilier_recus r on r.id = al.recu_id
  join public.employes e on e.id = al.employe_id
  join public.immobilier_locataires l
    on l.id = r.locataire_id and l.proprietaire_id = r.proprietaire_id
  where al.employe_id = public.current_employe_id()
    and al.lue_le is null
    and r.statut = 'EN_ATTENTE_PROPRIETAIRE'
  order by 7 desc
$function$;
revoke all on function public.notifications_actions_immobilier()
  from public, anon, authenticated;
grant execute on function public.notifications_actions_immobilier()
  to authenticated;

create or replace function public.marquer_action_immobilier_notifiee(
  p_action_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  update app_private.immobilier_alertes_actions
  set lue_le = now()
  where action_id = p_action_id
    and employe_id = public.current_employe_id()
    and lue_le is null;
  update app_private.immobilier_alertes_recus
  set lue_le = now()
  where recu_id = p_action_id
    and employe_id = public.current_employe_id()
    and lue_le is null;
  if public.current_employe_role() = 'PROPRIETAIRE' then
    update public.immobilier_actions_gestionnaires
    set notifie_le = now()
    where id = p_action_id and proprietaire_id = public.current_employe_id()
      and statut = 'EN_ATTENTE_PROPRIETAIRE';
  end if;
end
$function$;
revoke all on function public.marquer_action_immobilier_notifiee(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_action_immobilier_notifiee(uuid)
  to authenticated;
