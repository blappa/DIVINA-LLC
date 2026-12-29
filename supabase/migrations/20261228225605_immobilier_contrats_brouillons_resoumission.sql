alter table public.immobilier_actions_gestionnaires
  drop constraint if exists immobilier_actions_gestionnaires_statut_check;
alter table public.immobilier_actions_gestionnaires
  add constraint immobilier_actions_gestionnaires_statut_check
  check (statut in (
    'BROUILLON', 'EN_ATTENTE_PROPRIETAIRE', 'VALIDEE', 'REFUSEE'
  ));

create or replace function public.enregistrer_brouillon_contrat_immobilier(
  p_action_id uuid,
  p_proprietaire_id uuid,
  p_type_action text,
  p_titre text,
  p_details text,
  p_donnees jsonb
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_action_id uuid;
begin
  if auth.uid() is null or v_employee is null
    or coalesce(v_role, '') not in ('GESTIONNAIRE','PROPRIETAIRE','ADMINISTRATEUR')
    or p_type_action not in (
      'CONTRAT_CREER','CONTRAT_INITIAL','CONTRAT_PROLONGER','CONTRAT_MODIFIER'
    )
    or nullif(btrim(p_titre), '') is null
    or jsonb_typeof(p_donnees) <> 'object'
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    or (v_role = 'PROPRIETAIRE' and p_proprietaire_id <> v_employee)
    or (v_role = 'ADMINISTRATEUR'
      and not app_private.immobilier_peut_gerer(p_proprietaire_id)) then
    raise exception using errcode = '42501',
      message = 'Brouillon de contrat immobilier non autorisé.';
  end if;

  if p_action_id is null then
    insert into public.immobilier_actions_gestionnaires (
      proprietaire_id, gestionnaire_id, type_action, titre, details,
      donnees, statut
    ) values (
      p_proprietaire_id, v_employee, p_type_action,
      left(btrim(p_titre), 160), left(coalesce(p_details, ''), 2000),
      p_donnees, 'BROUILLON'
    ) returning id into v_action_id;
    return v_action_id;
  end if;

  select * into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id and a.proprietaire_id = p_proprietaire_id
  for update;
  if not found or v_action.type_action not like 'CONTRAT_%'
    or v_action.statut = 'EN_ATTENTE_PROPRIETAIRE'
    or (v_role = 'GESTIONNAIRE' and v_action.gestionnaire_id <> v_employee)
    or (v_action.statut = 'VALIDEE' and v_role = 'GESTIONNAIRE') then
    raise exception using errcode = '42501',
      message = 'Ce contrat ne peut pas être remis en brouillon par cet utilisateur.';
  end if;

  update public.immobilier_actions_gestionnaires set
    type_action = p_type_action,
    titre = left(btrim(p_titre), 160),
    details = left(coalesce(p_details, ''), 2000),
    donnees = p_donnees,
    statut = 'BROUILLON',
    motif_refus = null,
    traitee_le = null,
    traitee_par = null,
    notifie_le = null,
    gestionnaire_notifie_le = null
  where id = p_action_id;
  return p_action_id;
end
$function$;
revoke all on function public.enregistrer_brouillon_contrat_immobilier(
  uuid, uuid, text, text, text, jsonb
) from public, anon;
grant execute on function public.enregistrer_brouillon_contrat_immobilier(
  uuid, uuid, text, text, text, jsonb
) to authenticated;

create or replace function public.soumettre_brouillon_contrat_immobilier(
  p_action_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_action public.immobilier_actions_gestionnaires%rowtype;
begin
  if auth.uid() is null or v_employee is null
    or coalesce(v_role, '') not in ('GESTIONNAIRE','PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Soumission de contrat immobilier non autorisée.';
  end if;
  select * into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and app_private.immobilier_autorise_proprietaire(a.proprietaire_id)
    and (
      (v_role = 'PROPRIETAIRE' and a.proprietaire_id = v_employee)
      or (v_role = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
      or (v_role = 'GESTIONNAIRE' and a.gestionnaire_id = v_employee)
    )
  for update;
  if not found or v_action.type_action not like 'CONTRAT_%'
    or v_action.statut not in ('BROUILLON','REFUSEE') then
    raise exception using errcode = '22023',
      message = 'Seul un brouillon ou un contrat rejeté peut être soumis à nouveau.';
  end if;

  update public.immobilier_actions_gestionnaires set
    statut = 'EN_ATTENTE_PROPRIETAIRE',
    soumise_le = now(),
    traitee_le = null,
    traitee_par = null,
    motif_refus = null,
    notifie_le = null,
    gestionnaire_notifie_le = null
  where id = p_action_id;
end
$function$;
revoke all on function public.soumettre_brouillon_contrat_immobilier(uuid)
  from public, anon;
grant execute on function public.soumettre_brouillon_contrat_immobilier(uuid)
  to authenticated;

notify pgrst, 'reload schema';
