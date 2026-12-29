alter table public.immobilier_actions_gestionnaires
  add column if not exists donnees_rejetees jsonb;
update public.immobilier_actions_gestionnaires
set donnees_rejetees = donnees
where statut = 'REFUSEE' and donnees_rejetees is null;

create or replace function app_private.memoriser_donnees_rejetees_action_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if old.statut = 'EN_ATTENTE_PROPRIETAIRE'
     and new.statut = 'REFUSEE' then
    new.donnees_rejetees := old.donnees;
  end if;
  return new;
end
$function$;
revoke all on function app_private.memoriser_donnees_rejetees_action_immobilier()
  from public, anon, authenticated;
drop trigger if exists memoriser_donnees_rejetees_action_immobilier
  on public.immobilier_actions_gestionnaires;
create trigger memoriser_donnees_rejetees_action_immobilier
before update of statut on public.immobilier_actions_gestionnaires
for each row execute function app_private.memoriser_donnees_rejetees_action_immobilier();

drop function if exists public.actions_immobilier_historique();
create function public.actions_immobilier_historique()
returns table (
  id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, donnees_rejetees jsonb,
  statut text, motif_refus text, soumise_le timestamptz, traitee_le timestamptz
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  return query
    select a.id, a.proprietaire_id, a.gestionnaire_id, a.type_action,
      a.titre, a.details, a.donnees, a.donnees_rejetees, a.statut,
      a.motif_refus, a.soumise_le, a.traitee_le
    from public.immobilier_actions_gestionnaires a
    where (v_role = 'GESTIONNAIRE' and a.gestionnaire_id = v_employee)
      or (v_role = 'PROPRIETAIRE' and a.proprietaire_id = v_employee)
      or (v_role = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    order by a.soumise_le desc, a.id desc;
end
$function$;
revoke all on function public.actions_immobilier_historique()
  from public, anon, authenticated;
grant execute on function public.actions_immobilier_historique()
  to authenticated;

create or replace function public.supprimer_demande_immobiliere_rejetee(
  p_action_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null
     or coalesce(v_role, '') not in ('GESTIONNAIRE','PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Suppression non autorisée.';
  end if;

  delete from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and (
      (
        v_role = 'GESTIONNAIRE'
        and a.gestionnaire_id = v_employee
        and app_private.immobilier_autorise_proprietaire(a.proprietaire_id)
        and (
          (
            a.statut in ('BROUILLON','REFUSEE')
            and (a.type_action like 'CONTRAT\_%' escape '\'
              or a.type_action like 'FACTURE\_%' escape '\')
          )
          or (a.statut = 'BROUILLON' and a.type_action = 'LOCATAIRE_CREER')
        )
      )
      or (
        v_role = 'PROPRIETAIRE'
        and a.proprietaire_id = v_employee
        and a.statut in ('BROUILLON','EN_ATTENTE_PROPRIETAIRE','REFUSEE')
      )
      or (
        v_role = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id)
        and a.statut in ('BROUILLON','EN_ATTENTE_PROPRIETAIRE','REFUSEE')
      )
    );

  if not found then
    raise exception using errcode = '42501',
      message = 'Demande inaccessible ou non supprimable.';
  end if;
end
$function$;
revoke all on function public.supprimer_demande_immobiliere_rejetee(uuid)
  from public, anon;
grant execute on function public.supprimer_demande_immobiliere_rejetee(uuid)
  to authenticated;

create or replace function public.supprimer_locataire_immobilier(
  p_locataire_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_owner uuid;
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_contrat_historique boolean;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Archivage du locataire refusé.';
  end if;

  select l.proprietaire_id
  into v_owner
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found or (
    case when v_role = 'GESTIONNAIRE'
      then not app_private.immobilier_autorise_proprietaire(v_owner)
      else not app_private.immobilier_peut_gerer(v_owner)
    end
  ) then
    raise exception using errcode = '42501',
      message = 'Locataire inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' then
    raise exception using errcode = '42501',
      message = 'Un gestionnaire peut supprimer une demande de nouveau locataire uniquement tant qu’elle est en brouillon.';
  end if;

  select exists (
    select 1 from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id
      and c.proprietaire_id = v_owner
  ) into v_contrat_historique;
  if v_contrat_historique then
    raise exception using errcode = '42501',
      message = 'Un locataire ayant déjà eu un contrat ne peut pas être supprimé. Son historique est conservé.';
  end if;

  update public.immobilier_locataires set
    archive = true,
    date_sortie = coalesce(date_sortie, v_today),
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;
end
$function$;
revoke all on function public.supprimer_locataire_immobilier(uuid)
  from public, anon;
grant execute on function public.supprimer_locataire_immobilier(uuid)
  to authenticated;

notify pgrst, 'reload schema';
