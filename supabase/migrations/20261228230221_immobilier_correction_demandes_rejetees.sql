create or replace function public.supprimer_demande_immobiliere_rejetee(p_action_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null
     or public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    raise exception using errcode = '42501', message = 'Suppression non autorisée.';
  end if;
  delete from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id and a.gestionnaire_id = v_employee
    and a.statut in ('REFUSEE', 'BROUILLON')
    and (a.type_action like 'CONTRAT\_%' escape '\'
         or a.type_action like 'FACTURE\_%' escape '\')
    and app_private.immobilier_autorise_proprietaire(a.proprietaire_id);
  if not found then
    raise exception using errcode = '42501', message = 'Demande inaccessible ou non supprimable.';
  end if;
end
$function$;
revoke all on function public.supprimer_demande_immobiliere_rejetee(uuid) from public, anon;
grant execute on function public.supprimer_demande_immobiliere_rejetee(uuid) to authenticated;

create or replace function app_private.interdire_cloture_gestionnaire()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.type_action = 'LOCATAIRE_CLOTURER'
     and public.current_employe_role() = 'GESTIONNAIRE' then
    raise exception using errcode = '42501',
      message = 'La clôture est réservée au propriétaire et à l’administrateur.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.interdire_cloture_gestionnaire() from public, anon, authenticated;
drop trigger if exists interdire_cloture_gestionnaire on public.immobilier_actions_gestionnaires;
create trigger interdire_cloture_gestionnaire before insert on public.immobilier_actions_gestionnaires
for each row execute function app_private.interdire_cloture_gestionnaire();

create or replace function public.resoumettre_facture_immobiliere_rejetee(
  p_action_id uuid, p_modifications jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_donnees jsonb;
  v_key text;
begin
  if auth.uid() is null or public.current_employe_id() is null
     or public.current_employe_role() is distinct from 'GESTIONNAIRE'
     or jsonb_typeof(p_modifications) is distinct from 'object' then
    raise exception using errcode = '42501', message = 'Modification non autorisée.';
  end if;
  select * into v_action from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id and a.gestionnaire_id = public.current_employe_id()
    and a.statut = 'REFUSEE'
    and a.type_action in ('FACTURE_CREER', 'FACTURE_RECURRENTE_CREER')
    and app_private.immobilier_autorise_proprietaire(a.proprietaire_id)
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Facture rejetée inaccessible.';
  end if;
  for v_key in select jsonb_object_keys(p_modifications) loop
    if v_key not in ('nature', 'libelle', 'montant', 'document_path', 'type_contrat',
      'date_limite', 'periode_debut', 'periode_fin', 'justificatif_path',
      'montant_recu', 'date_paiement', 'mode_paiement', 'premiere_occurrence', 'frequence') then
      raise exception using errcode = '22023', message = 'Champ de facture non modifiable.';
    end if;
  end loop;
  v_donnees := v_action.donnees || p_modifications;
  if nullif(btrim(v_donnees->>'libelle'), '') is null
     or coalesce((v_donnees->>'montant')::bigint, 0) <= 0
     or coalesce((v_donnees->>'montant_recu')::bigint, 0) < 0
     or coalesce(v_donnees->>'nature', '') not in ('LOYER','EAU','ELECTRICITE','AUTRE_CHARGE')
     or (v_action.type_action = 'FACTURE_CREER' and nullif(v_donnees->>'date_limite','') is null)
     or (v_action.type_action = 'FACTURE_RECURRENTE_CREER' and
       (nullif(v_donnees->>'premiere_occurrence','') is null or
        coalesce(v_donnees->>'frequence', '') not in ('MENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','CONTRAT')))
     or (nullif(v_donnees->>'document_path','') is not null and split_part(v_donnees->>'document_path','/',1) <> v_action.proprietaire_id::text)
     or (nullif(v_donnees->>'justificatif_path','') is not null and split_part(v_donnees->>'justificatif_path','/',1) <> v_action.proprietaire_id::text) then
    raise exception using errcode = '22023', message = 'Données de facture invalides.';
  end if;
  update public.immobilier_actions_gestionnaires set
    donnees = v_donnees,
    details = (v_donnees->>'libelle') || ' · ' || (v_donnees->>'montant') || ' FCFA',
    statut = 'EN_ATTENTE_PROPRIETAIRE', soumise_le = now(),
    motif_refus = null, traitee_le = null, traitee_par = null,
    notifie_le = null, gestionnaire_notifie_le = null
  where id = p_action_id;
end
$function$;
revoke all on function public.resoumettre_facture_immobiliere_rejetee(uuid,jsonb) from public, anon;
grant execute on function public.resoumettre_facture_immobiliere_rejetee(uuid,jsonb) to authenticated;

notify pgrst, 'reload schema';

create or replace function public.cloturer_locataire_immobilier(
  p_locataire_id uuid,
  p_type_cloture text,
  p_montant_remboursement bigint
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
  v_logement uuid;
  v_statut_profil text;
  v_contrat_id uuid;
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_available bigint := 0;
  v_impute bigint := 0;
  v_refund_remaining bigint;
  v_bill record;
  v_caution record;
  v_bill_remaining bigint;
  v_caution_remaining bigint;
  v_part bigint;
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR')
    or p_locataire_id is null
    or p_type_cloture is null
    or p_type_cloture not in ('RESILIE','RUPTURE')
    or p_montant_remboursement is null or p_montant_remboursement < 0 then
    raise exception using errcode = '42501',
      message = 'Le propriétaire doit confirmer la clôture et son remboursement.';
  end if;

  select l.proprietaire_id, l.logement_id, l.statut_profil
  into v_owner, v_logement, v_statut_profil
  from public.immobilier_locataires l
  where l.id = p_locataire_id and l.archive is false
  for update;
  if not found or v_statut_profil = 'CLOTURE'
    or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501',
      message = 'Profil locataire inaccessible ou déjà clôturé.';
  end if;

  select c.id into v_contrat_id
  from public.immobilier_contrats c
  where c.locataire_id = p_locataire_id
    and c.proprietaire_id = v_owner
    and c.archive is false
    and c.statut = 'ACTIF'
  order by c.date_debut desc, c.created_at desc
  limit 1
  for update;
  if v_contrat_id is null then
    raise exception using errcode = '22023',
      message = 'Aucun contrat actif à clôturer pour ce locataire.';
  end if;

  select coalesce(sum(greatest(
    cp.montant - coalesce(r.montant,0) - coalesce(i.montant,0), 0
  )),0)::bigint into v_available
  from public.immobilier_paiements cp
  left join lateral (
    select coalesce(sum(p.montant),0)::bigint as montant
    from public.immobilier_paiements p
    where p.remboursement_de = cp.id and p.sens = 'SORTIE'
      and p.proprietaire_id = cp.proprietaire_id
  ) r on true
  left join lateral (
    select coalesce(sum(ci.montant),0)::bigint as montant
    from public.immobilier_imputations_caution ci
    where ci.caution_paiement_id = cp.id
      and ci.proprietaire_id = cp.proprietaire_id
  ) i on true
  where cp.proprietaire_id = v_owner and cp.locataire_id = p_locataire_id
    and cp.nature = 'CAUTION' and cp.sens = 'ENTREE';

  for v_bill in
    select f.id,
      greatest(f.montant - coalesce(p.montant,0) - coalesce(i.montant,0),0)::bigint
        as montant_restant
    from public.immobilier_factures f
    left join lateral (
      select coalesce(sum(case pay.sens when 'ENTREE' then pay.montant
        else -pay.montant end),0)::bigint as montant
      from public.immobilier_paiements pay
      where pay.facture_id = f.id and pay.proprietaire_id = f.proprietaire_id
    ) p on true
    left join lateral (
      select coalesce(sum(ci.montant),0)::bigint as montant
      from public.immobilier_imputations_caution ci
      where ci.facture_id = f.id and ci.proprietaire_id = f.proprietaire_id
    ) i on true
    where f.proprietaire_id = v_owner
      and f.locataire_id = p_locataire_id
      and f.archive is false
      and f.montant > coalesce(p.montant,0) + coalesce(i.montant,0)
    order by f.date_limite, f.created_at, f.id
    for update of f
  loop
    exit when v_available <= v_impute;
    v_bill_remaining := v_bill.montant_restant;
    for v_caution in
      select cp.id, cp.montant,
        coalesce(r.montant,0)::bigint as rembourse,
        coalesce(i.montant,0)::bigint as impute
      from public.immobilier_paiements cp
      left join lateral (
        select coalesce(sum(p.montant),0)::bigint as montant
        from public.immobilier_paiements p
        where p.remboursement_de = cp.id and p.sens = 'SORTIE'
          and p.proprietaire_id = cp.proprietaire_id
      ) r on true
      left join lateral (
        select coalesce(sum(ci.montant),0)::bigint as montant
        from public.immobilier_imputations_caution ci
        where ci.caution_paiement_id = cp.id
          and ci.proprietaire_id = cp.proprietaire_id
      ) i on true
      where cp.proprietaire_id = v_owner
        and cp.locataire_id = p_locataire_id
        and cp.nature = 'CAUTION' and cp.sens = 'ENTREE'
      order by cp.date_paiement, cp.id
      for update of cp
    loop
      exit when v_bill_remaining <= 0 or v_impute >= v_available;
      v_caution_remaining := greatest(
        v_caution.montant - v_caution.rembourse - v_caution.impute,0
      );
      if v_caution_remaining <= 0 then continue; end if;
      v_part := least(
        v_bill_remaining,
        v_caution_remaining,
        v_available - v_impute
      );
      insert into public.immobilier_imputations_caution (
        proprietaire_id, locataire_id, facture_id, caution_paiement_id,
        montant, cree_par
      ) values (
        v_owner, p_locataire_id, v_bill.id, v_caution.id, v_part, v_employee
      ) on conflict (caution_paiement_id, facture_id) do update
        set montant = public.immobilier_imputations_caution.montant + excluded.montant;
      v_bill_remaining := v_bill_remaining - v_part;
      v_impute := v_impute + v_part;
    end loop;
  end loop;

  v_refund_remaining := v_available - v_impute;
  if p_montant_remboursement > v_refund_remaining then
    raise exception using errcode = '22023',
      message = format(
        'Remboursement supérieur à la caution restante après factures : %s FCFA.',
        v_refund_remaining
      );
  end if;

  v_refund_remaining := p_montant_remboursement;
  for v_caution in
    select cp.id, cp.montant, cp.mode_paiement,
      coalesce(r.montant,0)::bigint as rembourse,
      coalesce(i.montant,0)::bigint as impute
    from public.immobilier_paiements cp
    left join lateral (
      select coalesce(sum(p.montant),0)::bigint as montant
      from public.immobilier_paiements p
      where p.remboursement_de = cp.id and p.sens = 'SORTIE'
        and p.proprietaire_id = cp.proprietaire_id
    ) r on true
    left join lateral (
      select coalesce(sum(ci.montant),0)::bigint as montant
      from public.immobilier_imputations_caution ci
      where ci.caution_paiement_id = cp.id
        and ci.proprietaire_id = cp.proprietaire_id
    ) i on true
    where cp.proprietaire_id = v_owner
      and cp.locataire_id = p_locataire_id
      and cp.nature = 'CAUTION' and cp.sens = 'ENTREE'
    order by cp.date_paiement, cp.id
    for update of cp
  loop
    exit when v_refund_remaining <= 0;
    v_caution_remaining := greatest(
      v_caution.montant - v_caution.rembourse - v_caution.impute,0
    );
    if v_caution_remaining <= 0 then continue; end if;
    v_part := least(v_refund_remaining, v_caution_remaining);
    perform public.enregistrer_paiement_immobilier(
      gen_random_uuid(), v_owner, p_locataire_id, v_logement,
      null, null, 'REMBOURSEMENT', 'SORTIE', v_part, v_today,
      null, null, case when v_caution.mode_paiement in ('ESPECE','MOMO')
        then v_caution.mode_paiement else 'MOMO' end,
      null, null,
      'Remboursement de caution après imputation des factures à la clôture.',
      v_caution.id
    );
    v_refund_remaining := v_refund_remaining - v_part;
  end loop;
  if v_refund_remaining > 0 then
    raise exception using errcode = '40001',
      message = 'La caution disponible a changé; relancez la clôture.';
  end if;

  update public.immobilier_contrats set
    statut = p_type_cloture,
    date_cloture = v_today,
    updated_at = now()
  where id = v_contrat_id and proprietaire_id = v_owner;
  update public.immobilier_locataires set
    statut_profil = 'CLOTURE',
    date_sortie = v_today,
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;
  update public.immobilier_logements set
    statut = 'DISPONIBLE',
    updated_at = now()
  where id = v_logement and proprietaire_id = v_owner
    and not exists (
      select 1 from public.immobilier_locataires l
      where l.proprietaire_id = v_owner and l.logement_id = v_logement
        and l.archive is false and l.date_sortie is null
    );
end
$function$;
