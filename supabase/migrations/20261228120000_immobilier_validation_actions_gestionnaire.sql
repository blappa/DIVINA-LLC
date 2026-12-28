create table if not exists public.immobilier_actions_gestionnaires (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  gestionnaire_id uuid not null references public.employes(id) on delete restrict,
  type_action text not null,
  titre text not null,
  details text not null default '',
  donnees jsonb not null,
  statut text not null default 'EN_ATTENTE_PROPRIETAIRE'
    check (statut in ('EN_ATTENTE_PROPRIETAIRE','VALIDEE','REFUSEE')),
  motif_refus text,
  soumise_le timestamptz not null default now(),
  traitee_le timestamptz,
  traitee_par uuid references public.employes(id) on delete set null,
  notifie_le timestamptz,
  gestionnaire_notifie_le timestamptz
);

create index if not exists immobilier_actions_gestionnaires_owner_pending_idx
  on public.immobilier_actions_gestionnaires(proprietaire_id, soumise_le desc)
  where statut = 'EN_ATTENTE_PROPRIETAIRE';
create index if not exists immobilier_actions_gestionnaires_manager_pending_idx
  on public.immobilier_actions_gestionnaires(gestionnaire_id, soumise_le desc);

alter table public.immobilier_actions_gestionnaires enable row level security;
revoke all on public.immobilier_actions_gestionnaires from public, anon, authenticated;
grant select on public.immobilier_actions_gestionnaires to authenticated;
drop policy if exists immobilier_actions_gestionnaires_select
  on public.immobilier_actions_gestionnaires;
create policy immobilier_actions_gestionnaires_select
  on public.immobilier_actions_gestionnaires for select to authenticated
  using (
    gestionnaire_id = public.current_employe_id()
    or (
      public.current_employe_role() = 'PROPRIETAIRE'
      and proprietaire_id = public.current_employe_id()
    )
  );

create or replace function public.soumettre_action_immobilier_gestionnaire(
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
  v_gestionnaire uuid := public.current_employe_id();
  v_id uuid;
begin
  if auth.uid() is null or v_role <> 'GESTIONNAIRE'
    or v_gestionnaire is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    or nullif(btrim(p_titre), '') is null
    or jsonb_typeof(p_donnees) <> 'object'
    or p_type_action is null or p_type_action not in (
      'IMMEUBLE_CREER','IMMEUBLE_MODIFIER','IMMEUBLE_ARCHIVER',
      'LOGEMENT_CREER','LOGEMENT_MODIFIER','LOGEMENT_ARCHIVER','LOGEMENT_STATUT',
      'LOCATAIRE_CREER','LOCATAIRE_MODIFIER','LOCATAIRE_ARCHIVER',
      'LOCATAIRE_CLOTURER',
      'DOCUMENT_AJOUTER','DOCUMENT_SUPPRIMER','CONTRAT_DOCUMENT_RETIRER',
      'CONTRAT_CREER','CONTRAT_INITIAL','CONTRAT_PROLONGER',
      'CONTRAT_MODIFIER','CONTRAT_ARCHIVER','PAIEMENT_ENREGISTRER',
      'FACTURE_CREER','FACTURE_RECURRENTE_CREER'
    ) then
    raise exception using errcode = '42501',
      message = 'Action immobilière gestionnaire non autorisée.';
  end if;
  insert into public.immobilier_actions_gestionnaires (
    proprietaire_id, gestionnaire_id, type_action, titre, details, donnees
  ) values (
    p_proprietaire_id, v_gestionnaire, p_type_action,
    left(btrim(p_titre), 160), left(coalesce(p_details, ''), 2000), p_donnees
  ) returning id into v_id;
  return v_id;
end
$function$;
revoke all on function public.soumettre_action_immobilier_gestionnaire(
  uuid, text, text, text, jsonb
) from public, anon;
grant execute on function public.soumettre_action_immobilier_gestionnaire(
  uuid, text, text, text, jsonb
) to authenticated;

create or replace function public.actions_immobilier_en_attente()
returns table (
  id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, statut text, motif_refus text,
  soumise_le timestamptz, traitee_le timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.proprietaire_id, a.gestionnaire_id, a.type_action,
    a.titre, a.details, a.donnees, a.statut, a.motif_refus,
    a.soumise_le, a.traitee_le
  from public.immobilier_actions_gestionnaires a
  where public.current_employe_role() = 'PROPRIETAIRE'
    and a.proprietaire_id = public.current_employe_id()
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  order by a.soumise_le, a.id
$function$;
revoke all on function public.actions_immobilier_en_attente()
  from public, anon;
grant execute on function public.actions_immobilier_en_attente()
  to authenticated;

create or replace function public.notifications_actions_immobilier()
returns table (
  id uuid, action_id uuid, destinataire_id uuid, role_destinataire text,
  titre text, message text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select a.id, a.id,
    case when public.current_employe_role() = 'PROPRIETAIRE'
      then a.proprietaire_id else a.gestionnaire_id end,
    public.current_employe_role(),
    case when public.current_employe_role() = 'PROPRIETAIRE'
      then 'Action immobilière à valider'
      else 'Décision du propriétaire sur une action immobilière' end,
    case when public.current_employe_role() = 'PROPRIETAIRE'
      then a.titre || ' · ' || a.details
      else a.titre || case when a.statut = 'VALIDEE'
        then ' : action validée.'
        else ' : action refusée. ' || coalesce(a.motif_refus, '') end end,
    a.soumise_le
  from public.immobilier_actions_gestionnaires a
  where (
    public.current_employe_role() = 'PROPRIETAIRE'
    and a.proprietaire_id = public.current_employe_id()
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
    and a.notifie_le is null
  ) or (
    public.current_employe_role() = 'GESTIONNAIRE'
    and a.gestionnaire_id = public.current_employe_id()
    and a.statut in ('VALIDEE','REFUSEE')
    and a.gestionnaire_notifie_le is null
  )
  order by a.soumise_le
$function$;
revoke all on function public.notifications_actions_immobilier()
  from public, anon;
grant execute on function public.notifications_actions_immobilier()
  to authenticated;

create or replace function public.marquer_action_immobilier_notifiee(
  p_action_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() = 'PROPRIETAIRE' then
    update public.immobilier_actions_gestionnaires
      set notifie_le = now()
      where id = p_action_id
        and proprietaire_id = public.current_employe_id()
        and statut = 'EN_ATTENTE_PROPRIETAIRE';
  elsif public.current_employe_role() = 'GESTIONNAIRE' then
    update public.immobilier_actions_gestionnaires
      set gestionnaire_notifie_le = now()
      where id = p_action_id
        and gestionnaire_id = public.current_employe_id()
        and statut in ('VALIDEE','REFUSEE');
  else
    raise exception using errcode = '42501',
      message = 'Notification immobilière inaccessible.';
  end if;
end
$function$;
revoke all on function public.marquer_action_immobilier_notifiee(uuid)
  from public, anon;
grant execute on function public.marquer_action_immobilier_notifiee(uuid)
  to authenticated;

create or replace function public.traiter_action_immobilier_gestionnaire(
  p_action_id uuid,
  p_accepter boolean,
  p_motif text default null,
  p_montant_remboursement bigint default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_d jsonb;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or public.current_employe_role() <> 'PROPRIETAIRE'
    or p_accepter is null then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut traiter une action du gestionnaire.';
  end if;
  select a.* into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and a.proprietaire_id = v_employee
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_action.proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Cette action n’est plus en attente ou est inaccessible.';
  end if;

  if p_accepter then
    v_d := v_action.donnees;
    case v_action.type_action
      when 'IMMEUBLE_CREER' then
        insert into public.immobilier_immeubles (
          proprietaire_id, groupe_id, nom, adresse, localisation
        ) values (
          v_action.proprietaire_id, (v_d->>'groupe_id')::uuid,
          v_d->>'nom', coalesce(v_d->>'adresse',''),
          coalesce(v_d->>'localisation','')
        );
      when 'IMMEUBLE_MODIFIER' then
        perform public.modifier_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid, v_d->>'nom',
          v_d->>'adresse', v_d->>'localisation'
        );
      when 'IMMEUBLE_ARCHIVER' then
        perform public.supprimer_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid
        );
      when 'LOGEMENT_CREER' then
        insert into public.immobilier_logements (
          proprietaire_id, immeuble_id, reference, etage,
          type_logement, loyer_mensuel
        ) values (
          v_action.proprietaire_id, (v_d->>'immeuble_id')::uuid,
          v_d->>'reference', coalesce(v_d->>'etage',''),
          coalesce(v_d->>'type_logement','AUTRE'),
          coalesce((v_d->>'loyer_mensuel')::bigint,0)
        );
      when 'LOGEMENT_MODIFIER' then
        perform public.modifier_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid, v_d->>'nom', v_d->>'reference'
        );
      when 'LOGEMENT_ARCHIVER' then
        perform public.supprimer_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid
        );
      when 'LOGEMENT_STATUT' then
        perform public.changer_statut_logement_immobilier(
          (v_d->>'logement_id')::uuid, v_d->>'action',
          v_d->>'motif', nullif(v_d->>'prochaine_echeance','')::date
        );
      when 'LOCATAIRE_CREER' then
        perform public.creer_locataire_immobilier(
          v_action.proprietaire_id, (v_d->>'logement_id')::uuid,
          v_d->>'prenom', v_d->>'nom', coalesce(v_d->>'telephone',''),
          coalesce(v_d->>'whatsapp',''), coalesce(v_d->>'email',''),
          v_d->>'numero_carte_identite',
          (v_d->>'date_delivrance_carte')::date,
          v_d->>'lieu_delivrance_carte', v_d->>'lieu_travail',
          v_d->>'fonction', (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_MODIFIER' then
        perform public.modifier_locataire_immobilier(
          (v_d->>'locataire_id')::uuid, v_d->>'prenom', v_d->>'nom',
          v_d->>'telephone', v_d->>'whatsapp', v_d->>'email',
          nullif(v_d->>'montant_caution','')::bigint,
          (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_ARCHIVER' then
        perform public.supprimer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid
        );
      when 'LOCATAIRE_CLOTURER' then
        perform public.cloturer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid,
          v_d->>'type_cloture',
          coalesce(p_montant_remboursement,
            (v_d->>'montant_remboursement')::bigint)
        );
      when 'DOCUMENT_AJOUTER' then
        insert into public.immobilier_documents_locataires (
          proprietaire_id, locataire_id, categorie, titre,
          date_document, document_path, cree_par
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          v_d->>'categorie', v_d->>'titre',
          (v_d->>'date_document')::date, v_d->>'document_path', v_employee
        );
      when 'DOCUMENT_SUPPRIMER' then
        perform public.supprimer_document_immobilier_locataire(
          (v_d->>'document_id')::uuid
        );
      when 'CONTRAT_DOCUMENT_RETIRER' then
        perform public.retirer_document_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'CONTRAT_CREER' then
        insert into public.immobilier_contrats (
          proprietaire_id, locataire_id, logement_id, date_debut,
          date_fin, premiere_echeance, loyer_mensuel, montant_caution,
          frequence, index_eau, index_electricite, document_path
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          coalesce((v_d->>'montant_caution')::bigint,0),
          v_d->>'frequence', coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path'
        );
      when 'CONTRAT_INITIAL' then
        perform public.creer_contrat_initial_immobilier(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'date_debut')::date, (v_d->>'date_fin')::date,
          (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          coalesce((v_d->>'versement_confirme')::boolean,false),
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path', v_d->>'justificatif_path'
        );
      when 'CONTRAT_PROLONGER' then
        perform public.prolonger_contrat_immobilier(
          (v_d->>'contrat_precedent_id')::uuid,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement', v_d->>'document_path',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'justificatif_path'
        );
      when 'CONTRAT_MODIFIER' then
        perform public.modifier_contrat_immobilier(
          (v_d->>'contrat_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'index_eau')::numeric,
          (v_d->>'index_electricite')::numeric
        );
      when 'CONTRAT_ARCHIVER' then
        perform public.supprimer_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'PAIEMENT_ENREGISTRER' then
        perform public.enregistrer_paiement_immobilier(
          (v_d->>'cle_operation')::uuid, v_action.proprietaire_id,
          (v_d->>'locataire_id')::uuid, (v_d->>'logement_id')::uuid,
          nullif(v_d->>'echeance_id','')::uuid,
          nullif(v_d->>'facture_id','')::uuid,
          v_d->>'nature', v_d->>'sens', (v_d->>'montant')::bigint,
          (v_d->>'date_paiement')::date,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'mode_paiement', v_d->>'reference_transaction',
          v_d->>'justificatif_path', v_d->>'observations',
          nullif(v_d->>'remboursement_de','')::uuid
        );
      when 'FACTURE_CREER' then
        perform public.creer_facture_immobiliere_avec_encaissement(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, v_d->>'nature', v_d->>'libelle',
          (v_d->>'date_limite')::date, (v_d->>'montant')::bigint,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'document_path', v_d->>'justificatif_path',
          coalesce((v_d->>'montant_recu')::bigint,0),
          nullif(v_d->>'date_paiement','')::date,
          coalesce(v_d->>'mode_paiement','ESPECE'),
          v_d->>'observations'
        );
      when 'FACTURE_RECURRENTE_CREER' then
        perform public.creer_facture_recurrente_immobiliere(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'contrat_id')::uuid,
          v_d->>'nature', v_d->>'libelle',
          (v_d->>'premiere_occurrence')::date,
          (v_d->>'montant')::bigint, v_d->>'frequence',
          v_d->>'document_path'
        );
        perform public.generer_factures_recurrentes_immobilier(
          v_action.proprietaire_id
        );
      else
        raise exception using errcode = '22023',
          message = 'Type d’action immobilière non pris en charge.';
    end case;
    update public.immobilier_actions_gestionnaires set
      statut = 'VALIDEE', traitee_le = now(), traitee_par = v_employee
    where id = p_action_id;
  else
    update public.immobilier_actions_gestionnaires set
      statut = 'REFUSEE', traitee_le = now(), traitee_par = v_employee,
      motif_refus = nullif(btrim(p_motif), '')
    where id = p_action_id;
  end if;
end
$function$;
revoke all on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) from public, anon;
grant execute on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) to authenticated;
create or replace function app_private.exiger_validation_proprietaire_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if v_role = 'GESTIONNAIRE' then
    if tg_table_name = 'immobilier_depenses'
      and tg_op = 'INSERT'
      and to_jsonb(new)->>'statut_validation' = 'EN_ATTENTE_PROPRIETAIRE' then
      return new;
    end if;
    raise exception using errcode = '42501',
      message = 'Cette action du gestionnaire doit être validée par le propriétaire.';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.exiger_validation_proprietaire_immobilier()
  from public, anon, authenticated;

do $migration$
declare
  v_table text;
begin
  foreach v_table in array array[
    'immobilier_immeubles','immobilier_logements','immobilier_locataires',
    'immobilier_contrats','immobilier_echeances','immobilier_paiements',
    'immobilier_depenses','immobilier_factures',
    'immobilier_factures_recurrentes','immobilier_documents_locataires',
    'immobilier_imputations_caution','immobilier_periodes_desactivation'
  ] loop
    execute format(
      'drop trigger if exists %I on public.%I',
      'immobilier_validation_proprietaire_' || v_table,
      v_table
    );
    execute format(
      'create trigger %I before insert or update or delete on public.%I '
      'for each row execute function app_private.exiger_validation_proprietaire_immobilier()',
      'immobilier_validation_proprietaire_' || v_table,
      v_table
    );
  end loop;
end
$migration$;
