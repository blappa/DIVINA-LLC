alter table public.immobilier_locataires
  add column if not exists statut_profil text not null default 'ACTIF';
alter table public.immobilier_locataires
  drop constraint if exists immobilier_locataires_statut_profil_check;
alter table public.immobilier_locataires
  add constraint immobilier_locataires_statut_profil_check
  check (statut_profil in ('ACTIF','CLOTURE'));
update public.immobilier_locataires
set statut_profil = 'CLOTURE'
where date_sortie is not null and statut_profil <> 'CLOTURE';

alter table public.immobilier_contrats
  add column if not exists date_cloture date;
alter table public.immobilier_contrats
  drop constraint if exists immobilier_contrats_statut_check;
alter table public.immobilier_contrats
  add constraint immobilier_contrats_statut_check
  check (statut in ('ACTIF','RENOUVELE','TERMINE','RESILIE','RUPTURE'));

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
  if auth.uid() is null or v_role <> 'PROPRIETAIRE'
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
revoke all on function public.cloturer_locataire_immobilier(uuid,text,bigint)
  from public, anon;
grant execute on function public.cloturer_locataire_immobilier(uuid,text,bigint)
  to authenticated;
