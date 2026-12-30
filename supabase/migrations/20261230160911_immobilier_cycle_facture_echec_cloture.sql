alter table public.immobilier_factures
  add column if not exists echec_le timestamptz;

-- Reattach older rent invoices after reanchoring dates so all tenant tabs
-- read the same canonical installment dates. Payment dates remain untouched.
with candidats as (
  select f.id as facture_id, e.id as echeance_id,
    row_number() over (
      partition by f.id
      order by abs(f.date_limite - e.date_limite), e.created_at, e.id
    ) as rang_facture,
    row_number() over (
      partition by e.id
      order by abs(f.date_limite - e.date_limite), f.created_at, f.id
    ) as rang_echeance
  from public.immobilier_factures f
  join public.immobilier_echeances e
    on e.proprietaire_id = f.proprietaire_id
    and e.locataire_id = f.locataire_id
    and e.logement_id = f.logement_id
    and date_trunc('month', e.date_limite::timestamp)
      = date_trunc('month', f.date_limite::timestamp)
  where f.echeance_id is null
    and f.archive is false
    and f.nature = 'LOYER'
    and coalesce(f.type_contrat, false) is false
    and f.facture_precedente_id is null
    and not exists (
      select 1 from public.immobilier_factures liee
      where liee.proprietaire_id = e.proprietaire_id
        and liee.echeance_id = e.id
    )
)
update public.immobilier_factures f
set echeance_id = c.echeance_id
from candidats c
where f.id = c.facture_id
  and c.rang_facture = 1
  and c.rang_echeance = 1;

update public.immobilier_factures f
set periode_debut = e.periode_debut,
    periode_fin = e.periode_fin,
    date_limite = e.date_limite,
    updated_at = now()
from public.immobilier_echeances e
where f.echeance_id = e.id
  and f.proprietaire_id = e.proprietaire_id
  and (f.periode_debut is distinct from e.periode_debut
    or f.periode_fin is distinct from e.periode_fin
    or f.date_limite is distinct from e.date_limite);

update public.immobilier_paiements p
set periode_debut = e.periode_debut,
    periode_fin = e.periode_fin
from public.immobilier_echeances e
where p.proprietaire_id = e.proprietaire_id
  and (p.echeance_id = e.id or p.facture_id in (
    select f.id from public.immobilier_factures f
    where f.echeance_id = e.id and f.proprietaire_id = e.proprietaire_id
  ))
  and (p.periode_debut is distinct from e.periode_debut
    or p.periode_fin is distinct from e.periode_fin);

-- Receipts retain the actual payment date, while their delay is recalculated
-- from the canonical due date now used by the tenant tabs.
update public.immobilier_recus r
set jours_retard = greatest(r.date_paiement - e.date_limite, 0)
from public.immobilier_factures f
join public.immobilier_echeances e
  on e.id = f.echeance_id and e.proprietaire_id = f.proprietaire_id
where r.proprietaire_id = f.proprietaire_id
  and r.facture_id = f.id
  and r.type = 'PAIEMENT_FACTURE'
  and r.date_paiement is not null
  and r.jours_retard is distinct from greatest(r.date_paiement - e.date_limite, 0);

create or replace function app_private.synchroniser_facture_echeance()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.periode_debut is distinct from old.periode_debut
    or new.periode_fin is distinct from old.periode_fin
    or new.date_limite is distinct from old.date_limite then
    update public.immobilier_factures f
    set periode_debut = new.periode_debut,
        periode_fin = new.periode_fin,
        date_limite = new.date_limite,
        updated_at = now()
    where f.echeance_id = new.id
      and f.proprietaire_id = new.proprietaire_id;
    update public.immobilier_paiements p
    set periode_debut = new.periode_debut,
        periode_fin = new.periode_fin
    where p.proprietaire_id = new.proprietaire_id
      and (p.echeance_id = new.id or p.facture_id in (
        select f.id from public.immobilier_factures f
        where f.echeance_id = new.id
          and f.proprietaire_id = new.proprietaire_id
      ))
      and (p.periode_debut is distinct from new.periode_debut
        or p.periode_fin is distinct from new.periode_fin);
    update public.immobilier_recus r
    set jours_retard = greatest(r.date_paiement - new.date_limite, 0)
    where r.proprietaire_id = new.proprietaire_id
      and r.type = 'PAIEMENT_FACTURE'
      and r.date_paiement is not null
      and r.facture_id in (
        select f.id from public.immobilier_factures f
        where f.echeance_id = new.id
          and f.proprietaire_id = new.proprietaire_id
      )
      and r.jours_retard is distinct from greatest(r.date_paiement - new.date_limite, 0);
  end if;
  return new;
end
$function$;

create or replace view public.immobilier_v_echeances
with (security_invoker = true)
as
select e.id, e.proprietaire_id, e.contrat_id, e.locataire_id, e.logement_id,
  e.periode_debut, e.periode_fin, e.date_limite, e.montant_attendu,
  coalesce(p.montant_paye, 0)::bigint as montant_paye,
  greatest(e.montant_attendu - coalesce(p.montant_paye, 0), 0)::bigint
    as montant_restant,
  greatest(
    ((now() at time zone 'Africa/Douala')::date - e.date_limite) - coalesce((
      select sum(greatest(
        least(coalesce((d.reactive_le at time zone 'Africa/Douala')::date,
          (now() at time zone 'Africa/Douala')::date),
          (now() at time zone 'Africa/Douala')::date)
        - greatest((d.desactive_le at time zone 'Africa/Douala')::date, e.date_limite),
        0
      ))::integer
      from public.immobilier_periodes_desactivation d
      where d.logement_id = e.logement_id
        and d.proprietaire_id = e.proprietaire_id
        and (d.desactive_le at time zone 'Africa/Douala')::date
          <= (now() at time zone 'Africa/Douala')::date
        and coalesce((d.reactive_le at time zone 'Africa/Douala')::date,
          (now() at time zone 'Africa/Douala')::date) > e.date_limite
    ), 0), 0) as jours_retard,
  case
    when e.montant_attendu <= coalesce(p.montant_paye, 0) then 'PAYEE'
    when lg.archive then 'SUSPENDUE'
    when exists (
      select 1 from public.immobilier_factures f
      where f.proprietaire_id = e.proprietaire_id
        and f.echeance_id = e.id and f.echec_le is not null
    ) then 'ECHEC'
    when e.date_limite <= (now() at time zone 'Africa/Douala')::date
      then 'RETARD'
    when coalesce(p.montant_paye, 0) > 0 then 'PARTIELLE'
    when c.frequence <> 'TOTALITE'
      and e.date_limite <= (now() at time zone 'Africa/Douala')::date + 7
      then 'A_ECHEANCE'
    else 'A_VENIR'
  end as statut,
  e.created_at, e.updated_at, lg.archive as logement_desactive,
  c.archive as contrat_supprime, e.groupe_id
from public.immobilier_echeances e
join public.immobilier_logements lg
  on lg.id = e.logement_id and lg.proprietaire_id = e.proprietaire_id
join public.immobilier_contrats c
  on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = e.proprietaire_id
    and (p.echeance_id = e.id or p.facture_id in (
      select f.id from public.immobilier_factures f
      where f.echeance_id = e.id and f.proprietaire_id = e.proprietaire_id
    ))
) p on true;

create or replace view public.immobilier_v_factures
with (security_invoker = true)
as
select f.id, f.proprietaire_id, f.locataire_id, f.logement_id, f.nature,
  f.libelle, f.periode_debut, f.periode_fin, f.date_limite, f.montant,
  f.document_path,
  (coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0))::bigint
    as montant_paye,
  greatest(f.montant - coalesce(p.montant_paye, 0)
    - coalesce(c.montant_impute, 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - f.date_limite), 0)
    as jours_retard,
  case
    when f.montant <= coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0)
      then 'PAYEE'
    when f.echec_le is not null then 'ECHEC'
    when f.date_limite <= (now() at time zone 'Africa/Douala')::date
      then 'RETARD'
    when coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0) > 0
      then 'INSUFFISANTE'
    when f.date_limite <= (now() at time zone 'Africa/Douala')::date + 7
      then 'EN_COURS'
    else 'OUVERTE'
  end as statut,
  f.archive, f.created_at, f.updated_at,
  f.facture_recurrente_id, f.date_occurrence,
  coalesce(c.montant_impute, 0)::bigint as montant_caution_impute,
  f.reference, f.facture_precedente_id, f.type_contrat, f.contrat_facture_id,
  f.echeance_id, f.echec_le
from public.immobilier_factures f
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = f.proprietaire_id
    and (p.facture_id = f.id or
      (f.echeance_id is not null and p.echeance_id = f.echeance_id))
) p on true
left join lateral (
  select coalesce(sum(i.montant), 0)::bigint as montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
) c on true;
revoke all on public.immobilier_v_echeances, public.immobilier_v_factures
  from public, anon;
grant select on public.immobilier_v_echeances, public.immobilier_v_factures
  to authenticated;

create or replace function public.immobilier_resume_gestionnaire()
returns table (
  proprietaire_id uuid,
  locataire_id uuid,
  locataire text,
  immeuble text,
  logement text,
  statut text,
  jours_retard integer,
  prochaine_echeance date
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au gestionnaire.';
  end if;
  return query
  select l.proprietaire_id, l.id, concat_ws(' ', l.prenom, l.nom),
    i.nom, g.reference,
    case when coalesce(s.en_retard, false) then 'RETARD' else 'EN_REGLE' end,
    coalesce(s.jours_retard, 0)::integer, s.prochaine
  from public.immobilier_locataires l
  join public.immobilier_logements g on g.id = l.logement_id
    and g.proprietaire_id = l.proprietaire_id and g.archive is false
  join public.immobilier_immeubles i on i.id = g.immeuble_id
    and i.proprietaire_id = g.proprietaire_id
  left join lateral (
    select max(v.date_limite) filter (where v.date_limite >=
        (now() at time zone 'Africa/Douala')::date) as prochaine,
      max(v.jours_retard) filter (where v.montant_restant > 0) as jours_retard,
      bool_or(v.statut in ('RETARD', 'ECHEC') and v.montant_restant > 0)
        as en_retard
    from public.immobilier_v_echeances v
    where v.proprietaire_id = l.proprietaire_id
      and v.locataire_id = l.id and v.logement_desactive is false
      and v.contrat_supprime is false
  ) s on true
  where l.archive is false
    and app_private.immobilier_autorise_proprietaire(l.proprietaire_id)
  order by coalesce(s.en_retard, false) desc,
    s.jours_retard desc nulls last, l.nom, l.prenom;
end
$function$;
revoke all on function public.immobilier_resume_gestionnaire()
  from public, anon;
grant execute on function public.immobilier_resume_gestionnaire()
  to authenticated;

create or replace function app_private.finaliser_echeances_locataire_cloture(
  p_proprietaire_id uuid,
  p_locataire_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_echec record;
begin
  select d.id, d.date_limite
  into v_echec
  from public.immobilier_v_echeances d
  where d.proprietaire_id = p_proprietaire_id
    and d.locataire_id = p_locataire_id
    and d.montant_restant > 0
    and d.jours_retard >= 44
  order by d.date_limite, d.id
  limit 1;
  if not found then return; end if;

  update public.immobilier_factures f
  set echec_le = coalesce(f.echec_le, now()), updated_at = now()
  where f.proprietaire_id = p_proprietaire_id
    and f.locataire_id = p_locataire_id
    and f.echeance_id = v_echec.id
    and f.archive is false
    and not exists (
      select 1 from public.immobilier_v_factures v
      where v.id = f.id and v.proprietaire_id = p_proprietaire_id
        and v.montant_restant <= 0
    );

  delete from public.immobilier_notifications n
  where n.proprietaire_id = p_proprietaire_id
    and n.type_cible = 'ECHEANCE'
    and n.cible_id in (
      select e.id
      from public.immobilier_echeances e
      join public.immobilier_v_echeances d
        on d.id = e.id and d.proprietaire_id = e.proprietaire_id
      where e.proprietaire_id = p_proprietaire_id
        and e.locataire_id = p_locataire_id
        and e.date_limite > v_echec.date_limite
        and d.montant_restant > 0 and d.montant_paye = 0
        and not exists (
          select 1 from public.immobilier_paiements p
          where p.proprietaire_id = e.proprietaire_id
            and p.echeance_id = e.id
        )
    );

  update public.immobilier_documents_locataires doc
  set echeance_id = null
  where doc.proprietaire_id = p_proprietaire_id
    and doc.locataire_id = p_locataire_id
    and doc.echeance_id in (
      select e.id
      from public.immobilier_echeances e
      join public.immobilier_v_echeances d
        on d.id = e.id and d.proprietaire_id = e.proprietaire_id
      where e.proprietaire_id = p_proprietaire_id
        and e.locataire_id = p_locataire_id
        and e.date_limite > v_echec.date_limite
        and d.montant_restant > 0 and d.montant_paye = 0
        and not exists (
          select 1 from public.immobilier_paiements p
          where p.proprietaire_id = e.proprietaire_id
            and p.echeance_id = e.id
        )
    );

  delete from public.immobilier_factures f
  where f.proprietaire_id = p_proprietaire_id
    and f.locataire_id = p_locataire_id
    and f.archive is false
    and f.echeance_id in (
      select e.id
      from public.immobilier_echeances e
      join public.immobilier_v_echeances d
        on d.id = e.id and d.proprietaire_id = e.proprietaire_id
      where e.proprietaire_id = p_proprietaire_id
        and e.locataire_id = p_locataire_id
        and e.date_limite > v_echec.date_limite
        and d.montant_restant > 0 and d.montant_paye = 0
        and not exists (
          select 1 from public.immobilier_paiements p
          where p.proprietaire_id = e.proprietaire_id
            and p.echeance_id = e.id
        )
    )
    and not exists (
      select 1 from public.immobilier_paiements p
      where p.proprietaire_id = f.proprietaire_id
        and (p.facture_id = f.id or p.echeance_id = f.echeance_id)
    )
    and not exists (
      select 1 from public.immobilier_recus r
      where r.proprietaire_id = f.proprietaire_id and r.facture_id = f.id
    )
    and not exists (
      select 1 from public.immobilier_imputations_caution i
      where i.proprietaire_id = f.proprietaire_id and i.facture_id = f.id
    )
    and not exists (
      select 1 from public.immobilier_factures suivante
      where suivante.proprietaire_id = f.proprietaire_id
        and suivante.facture_precedente_id = f.id
    );

  delete from public.immobilier_echeances e
  where e.proprietaire_id = p_proprietaire_id
    and e.locataire_id = p_locataire_id
    and e.date_limite > v_echec.date_limite
    and exists (
      select 1 from public.immobilier_v_echeances d
      where d.id = e.id and d.proprietaire_id = e.proprietaire_id
        and d.montant_restant > 0 and d.montant_paye = 0
    )
    and not exists (
      select 1 from public.immobilier_paiements p
      where p.proprietaire_id = e.proprietaire_id and p.echeance_id = e.id
    )
    and not exists (
      select 1 from public.immobilier_factures f
      where f.proprietaire_id = e.proprietaire_id and f.echeance_id = e.id
    );
end
$function$;
revoke all on function app_private.finaliser_echeances_locataire_cloture(uuid, uuid)
  from public, anon, authenticated;

create or replace function app_private.apres_cloture_locataire_echec_facture()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if old.statut_profil is distinct from 'CLOTURE'
    and new.statut_profil = 'CLOTURE' then
    perform app_private.finaliser_echeances_locataire_cloture(
      new.proprietaire_id, new.id
    );
  end if;
  return new;
end
$function$;
revoke all on function app_private.apres_cloture_locataire_echec_facture()
  from public, anon, authenticated;
drop trigger if exists immobilier_locataire_finaliser_echec_facture
  on public.immobilier_locataires;
create trigger immobilier_locataire_finaliser_echec_facture
after update of statut_profil on public.immobilier_locataires
for each row execute function app_private.apres_cloture_locataire_echec_facture();

notify pgrst, 'reload schema';
