create table public.immobilier_recus (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  locataire_id uuid not null,
  contrat_id uuid,
  reference text not null check (reference ~ '^[A-Z0-9]{2}-[A-Z0-9]{2}$'),
  type text not null check (type in ('REMBOURSEMENT_CAUTION', 'AUTRE')),
  montant_remboursement bigint not null default 0,
  montant_caution bigint not null default 0 check (montant_caution >= 0),
  compte_tresorerie text not null default 'ESPECE'
    check (compte_tresorerie in ('ESPECE', 'MOMO')),
  description text not null check (length(btrim(description)) > 0),
  statut text not null check (statut in ('EN_ATTENTE_PROPRIETAIRE', 'VALIDEE', 'REJETEE')),
  motif_rejet text,
  cree_par uuid not null references public.employes(id) on delete restrict,
  valide_par uuid references public.employes(id) on delete restrict,
  valide_le timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (proprietaire_id, reference),
  unique (id, proprietaire_id),
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete restrict,
  foreign key (contrat_id, proprietaire_id)
    references public.immobilier_contrats(id, proprietaire_id) on delete restrict,
  check (type = 'REMBOURSEMENT_CAUTION' or montant_remboursement = 0),
  check (type = 'REMBOURSEMENT_CAUTION' or contrat_id is null),
  check (montant_remboursement <> '-9223372036854775808'::bigint)
);

create index immobilier_recus_locataire_date_idx
  on public.immobilier_recus (proprietaire_id, locataire_id, created_at desc);
create index immobilier_recus_contrat_statut_idx
  on public.immobilier_recus (proprietaire_id, contrat_id, statut)
  where type = 'REMBOURSEMENT_CAUTION';

create function app_private.immobilier_acces_recus(
  p_proprietaire_id uuid,
  p_ecriture boolean default false
)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select app_private.immobilier_peut_gerer(p_proprietaire_id)
    or exists (
      select 1 from public.employes e
      join app_private.droits_modules d on d.employe_id = e.id
      where e.auth_user_id = auth.uid() and e.actif
        and e.role = 'GESTIONNAIRE'
        and (not p_ecriture or not e.lecture_seule)
        and d.immobilier_gestionnaire
        and app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    )
$function$;
revoke all on function app_private.immobilier_acces_recus(uuid,boolean)
  from public, anon;
grant execute on function app_private.immobilier_acces_recus(uuid,boolean)
  to authenticated;

alter table public.immobilier_recus enable row level security;
revoke all on public.immobilier_recus from public, anon, authenticated;
grant select on public.immobilier_recus to authenticated;
create policy immobilier_recus_select
  on public.immobilier_recus for select to authenticated
  using (app_private.immobilier_acces_recus(proprietaire_id, false));

create function app_private.appliquer_mouvement_recu_caution(
  p_recu_id uuid,
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_reference text,
  p_montant bigint,
  p_compte text,
  p_description text
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_type text;
  v_montant bigint;
begin
  if p_montant = 0 then return; end if;
  select e.groupe_id into v_groupe
  from public.employes e
  where e.id = p_proprietaire_id and e.role = 'PROPRIETAIRE' and e.actif;
  if v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Groupe du propriétaire introuvable.';
  end if;
  if p_compte is null or p_compte not in ('ESPECE', 'MOMO') then
    raise exception using errcode = '22023', message = 'Compte invalide.';
  end if;

  v_type := case when p_montant > 0 then 'RETRAIT' else 'VERSEMENT' end;
  v_montant := abs(p_montant);
  perform c.id from public.tresorerie_comptes c
  where c.type = p_compte for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable.';
  end if;

  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description,
    cree_par, cle_operation, groupe_id, reference_transaction,
    source_transaction, immobilier_proprietaire_id
  ) values (
    v_type, v_montant,
    case when p_montant > 0 then p_compte else null end,
    case when p_montant < 0 then p_compte else null end,
    format('Immobilier · reçu %s · locataire %s · %s FCFA',
      p_reference, p_locataire_id, p_description),
    auth.uid(), p_recu_id, v_groupe, p_reference,
    'IMMOBILIER', p_proprietaire_id
  );
end
$function$;
revoke all on function app_private.appliquer_mouvement_recu_caution(
  uuid, uuid, uuid, text, bigint, text, text
) from public, anon, authenticated;

create function public.creer_recu_immobilier(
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
  if p_type = 'AUTRE' and p_montant_remboursement <> 0 then
    raise exception using errcode = '22023', message = 'Un reçu autre ne modifie pas la caution.';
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
    p_reference, p_type,
    case when p_type = 'REMBOURSEMENT_CAUTION' then p_montant_remboursement else 0 end,
    case when p_type = 'REMBOURSEMENT_CAUTION' then v_contract.montant_caution else 0 end,
    p_compte, btrim(p_description), v_status, v_employee,
    case when v_status = 'VALIDEE' then v_employee else null end,
    case when v_status = 'VALIDEE' then now() else null end
  ) returning id into v_id;

  if v_status = 'VALIDEE' and p_type = 'REMBOURSEMENT_CAUTION' then
    perform app_private.appliquer_mouvement_recu_caution(
      v_id, v_tenant.proprietaire_id, p_locataire_id, p_reference,
      p_montant_remboursement, p_compte, btrim(p_description)
    );
  end if;
  return v_id;
end
$function$;
revoke all on function public.creer_recu_immobilier(uuid,text,text,bigint,text,text)
  from public, anon;
grant execute on function public.creer_recu_immobilier(uuid,text,text,bigint,text,text)
  to authenticated;

create function public.decider_recu_immobilier(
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

  if p_accepter and v_recu.type = 'REMBOURSEMENT_CAUTION' then
    perform app_private.appliquer_mouvement_recu_caution(
      v_recu.id, v_recu.proprietaire_id, v_recu.locataire_id,
      v_recu.reference, v_recu.montant_remboursement,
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

create function app_private.verifier_recu_caution_avant_nouveau_contrat()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_contract uuid;
begin
  select c.id into v_contract
  from public.immobilier_contrats c
  where c.locataire_id = new.locataire_id
    and c.proprietaire_id = new.proprietaire_id and not c.archive
    and (c.statut in ('TERMINE','RESILIE','RUPTURE') or c.date_cloture is not null)
  order by coalesce(c.date_cloture, c.date_fin) desc, c.created_at desc
  limit 1;
  if v_contract is not null and not exists (
    select 1 from public.immobilier_recus r
    where r.proprietaire_id = new.proprietaire_id
      and r.locataire_id = new.locataire_id and r.contrat_id = v_contract
      and r.type = 'REMBOURSEMENT_CAUTION' and r.statut = 'VALIDEE'
  ) then
    raise exception using errcode = '23514',
      message = 'Créez et faites valider un reçu de remboursement de la caution du contrat précédent avant de créer le nouveau contrat.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_recu_caution_avant_nouveau_contrat()
  from public, anon, authenticated;
create trigger immobilier_recu_caution_avant_nouveau_contrat
before insert on public.immobilier_contrats
for each row execute function app_private.verifier_recu_caution_avant_nouveau_contrat();
