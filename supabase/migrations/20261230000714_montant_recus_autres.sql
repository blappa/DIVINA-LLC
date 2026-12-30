-- Les reçus « Autres » conservent leur montant et créditent la trésorerie.
alter table public.immobilier_recus
  drop constraint if exists immobilier_recus_check,
  add constraint immobilier_recus_montant_type_check check (
    type in ('REMBOURSEMENT_CAUTION', 'AUTRE')
    or montant_remboursement = 0
  );

create or replace function public.creer_recu_immobilier(
  p_locataire_id uuid,
  p_reference text,
  p_type text,
  p_montant_remboursement bigint,
  p_compte text,
  p_description text
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_tenant public.immobilier_locataires%rowtype;
  v_contract public.immobilier_contrats%rowtype;
  v_status text;
  v_id uuid;
begin
  if auth.uid() is null or v_role is null
    or v_role not in ('GESTIONNAIRE','PROPRIETAIRE','ADMINISTRATEUR')
    or p_locataire_id is null
    or p_reference is null
    or p_reference !~ '^[A-Z0-9]{2}-[A-Z0-9]{2}$'
    or p_type is null
    or p_type not in ('REMBOURSEMENT_CAUTION','AUTRE')
    or p_montant_remboursement is null
    or p_montant_remboursement = '-9223372036854775808'::bigint
    or p_compte is null
    or p_compte not in ('ESPECE','MOMO')
    or nullif(btrim(p_description), '') is null then
    raise exception using errcode = '22023', message = 'Données du reçu invalides.';
  end if;
  if p_type = 'AUTRE' and p_montant_remboursement < 0 then
    raise exception using errcode = '22023',
      message = 'Le montant du reçu autre doit être positif ou nul.';
  end if;

  select l.* into v_tenant from public.immobilier_locataires l
  where l.id = p_locataire_id and not l.archive for update;
  if not found or not app_private.immobilier_autorise_proprietaire(v_tenant.proprietaire_id) then
    raise exception using errcode = '42501', message = 'Profil locataire inaccessible.';
  end if;
  if not app_private.immobilier_acces_recus(v_tenant.proprietaire_id, true) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;

  if p_type = 'REMBOURSEMENT_CAUTION' then
    select c.* into v_contract
    from public.immobilier_contrats c
    where c.locataire_id = p_locataire_id
      and c.proprietaire_id = v_tenant.proprietaire_id and not c.archive
      and (c.statut in ('TERMINE','RESILIE','RUPTURE') or c.date_cloture is not null)
    order by coalesce(c.date_cloture, c.date_fin) desc, c.created_at desc
    limit 1 for update;
    if not found then
      raise exception using errcode = '22023',
        message = 'Aucun contrat clôturé avec une caution à rembourser.';
    end if;
    if exists (
      select 1 from public.immobilier_recus r
      where r.contrat_id = v_contract.id and r.proprietaire_id = v_tenant.proprietaire_id
        and r.type = 'REMBOURSEMENT_CAUTION'
        and r.statut in ('EN_ATTENTE_PROPRIETAIRE','VALIDEE')
    ) then
      raise exception using errcode = '23505',
        message = 'Un reçu de remboursement existe déjà pour le contrat précédent.';
    end if;
  end if;

  v_status := case when v_role = 'GESTIONNAIRE'
    then 'EN_ATTENTE_PROPRIETAIRE' else 'VALIDEE' end;
  insert into public.immobilier_recus (
    proprietaire_id, locataire_id, contrat_id, reference, type,
    montant_remboursement, montant_caution, compte_tresorerie,
    description, statut, cree_par, valide_par, valide_le
  ) values (
    v_tenant.proprietaire_id, p_locataire_id,
    case when p_type = 'REMBOURSEMENT_CAUTION' then v_contract.id else null end,
    p_reference, p_type, p_montant_remboursement,
    case when p_type = 'REMBOURSEMENT_CAUTION' then v_contract.montant_caution else 0 end,
    p_compte, btrim(p_description), v_status, v_employee,
    case when v_status = 'VALIDEE' then v_employee else null end,
    case when v_status = 'VALIDEE' then now() else null end
  ) returning id into v_id;

  if v_status = 'VALIDEE' then
    perform app_private.appliquer_mouvement_recu_caution(
      v_id, v_tenant.proprietaire_id, p_locataire_id, p_reference,
      case when p_type = 'AUTRE' then -p_montant_remboursement
        else p_montant_remboursement end,
      p_compte, btrim(p_description)
    );
  end if;
  return v_id;
end
$function$;
revoke all on function public.creer_recu_immobilier(uuid,text,text,bigint,text,text)
  from public, anon;
grant execute on function public.creer_recu_immobilier(uuid,text,text,bigint,text,text)
  to authenticated;

create or replace function public.decider_recu_immobilier(
  p_recu_id uuid,
  p_accepter boolean,
  p_motif text default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_recu public.immobilier_recus%rowtype;
begin
  if auth.uid() is null or v_role not in ('PROPRIETAIRE','ADMINISTRATEUR')
    or p_recu_id is null or p_accepter is null then
    raise exception using errcode = '42501', message = 'Décision propriétaire requise.';
  end if;
  select r.* into v_recu from public.immobilier_recus r
  where r.id = p_recu_id for update;
  if not found or not app_private.immobilier_peut_gerer(v_recu.proprietaire_id) then
    raise exception using errcode = '42501', message = 'Reçu inaccessible.';
  end if;
  if v_recu.statut <> 'EN_ATTENTE_PROPRIETAIRE' then
    raise exception using errcode = '55000', message = 'Ce reçu a déjà été traité.';
  end if;

  if p_accepter and v_recu.type in ('REMBOURSEMENT_CAUTION','AUTRE') then
    perform app_private.appliquer_mouvement_recu_caution(
      v_recu.id, v_recu.proprietaire_id, v_recu.locataire_id,
      v_recu.reference,
      case when v_recu.type = 'AUTRE' then -v_recu.montant_remboursement
        else v_recu.montant_remboursement end,
      v_recu.compte_tresorerie, v_recu.description
    );
  end if;
  update public.immobilier_recus set
    statut = case when p_accepter then 'VALIDEE' else 'REJETEE' end,
    motif_rejet = case when p_accepter then null else nullif(btrim(p_motif), '') end,
    valide_par = v_employee, valide_le = now(), updated_at = now()
  where id = p_recu_id;
end
$function$;
revoke all on function public.decider_recu_immobilier(uuid,boolean,text)
  from public, anon;
grant execute on function public.decider_recu_immobilier(uuid,boolean,text)
  to authenticated;

notify pgrst, 'reload schema';
