create or replace function app_private.ancrer_echeance_au_jour_contrat()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_premiere_echeance date;
  v_date_fin date;
  v_frequence text;
  v_intervalle integer;
  v_date_source date;
  v_decalage_mois integer;
  v_debut_mois date;
  v_jour integer;
  v_date_attendue date;
begin
  if new.contrat_id is null then
    return new;
  end if;

  select c.premiere_echeance, c.date_fin, c.frequence, c.intervalle_mois
    into v_premiere_echeance, v_date_fin, v_frequence, v_intervalle
  from public.immobilier_contrats c
  where c.id = new.contrat_id
    and c.proprietaire_id = new.proprietaire_id;

  if not found
    or v_frequence = 'TOTALITE'
    or v_premiere_echeance is null then
    return new;
  end if;

  v_intervalle := case v_frequence
    when 'BIMENSUELLE' then 2
    when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6
    when 'ANNUELLE' then 12
    when 'PERSONNALISEE' then greatest(coalesce(v_intervalle, 1), 1)
    else 1
  end;
  v_date_source := coalesce(new.date_limite, new.periode_debut);
  if v_date_source is null then
    return new;
  end if;

  v_decalage_mois :=
    (extract(year from v_date_source)::integer
      - extract(year from v_premiere_echeance)::integer) * 12
    + extract(month from v_date_source)::integer
      - extract(month from v_premiere_echeance)::integer;
  if v_decalage_mois < 0 or mod(v_decalage_mois, v_intervalle) <> 0 then
    return new;
  end if;

  v_debut_mois := (
    date_trunc('month', v_premiere_echeance::timestamp)
      + make_interval(months => v_decalage_mois)
  )::date;
  v_jour := least(
    extract(day from v_premiere_echeance)::integer,
    extract(day from (v_debut_mois + interval '1 month' - interval '1 day'))::integer
  );
  v_date_attendue := v_debut_mois + v_jour - 1;

  new.date_limite := v_date_attendue;
  if tg_op = 'INSERT' then
    new.periode_debut := v_date_attendue;
    new.periode_fin := least(
      v_date_fin,
      (v_date_attendue::timestamp
        + make_interval(months => v_intervalle)
        - interval '1 day')::date
    );
  end if;
  return new;
end
$function$;

revoke all on function app_private.ancrer_echeance_au_jour_contrat()
  from public, anon, authenticated;
drop trigger if exists ancrer_echeance_au_jour_contrat
  on public.immobilier_echeances;
create trigger ancrer_echeance_au_jour_contrat
before insert or update of contrat_id, periode_debut, periode_fin, date_limite
on public.immobilier_echeances
for each row
execute function app_private.ancrer_echeance_au_jour_contrat();

update public.immobilier_echeances e
set date_limite = e.date_limite
from public.immobilier_contrats c
where c.id = e.contrat_id
  and c.proprietaire_id = e.proprietaire_id
  and c.frequence <> 'TOTALITE';

update public.immobilier_factures f
set date_limite = e.date_limite,
    updated_at = now()
from public.immobilier_echeances e
where f.echeance_id = e.id
  and f.proprietaire_id = e.proprietaire_id
  and f.date_limite is distinct from e.date_limite;

create or replace view public.immobilier_v_contrats_resume
with (security_invoker = true)
as
select
  c.id,
  c.proprietaire_id,
  c.locataire_id,
  c.logement_id,
  c.contrat_precedent_id,
  c.date_debut,
  c.date_fin,
  c.premiere_echeance,
  c.loyer_mensuel,
  c.montant_caution,
  c.frequence,
  c.intervalle_mois,
  c.document_path,
  c.statut,
  c.created_at,
  c.updated_at,
  c.archive,
  c.supprime_le,
  c.supprime_par,
  c.versement_initial_annonce,
  c.date_versement_initial,
  c.versement_initial_confirme,
  c.confirme_par_proprietaire,
  c.confirme_le,
  c.confirme_par,
  c.index_eau,
  c.index_electricite,
  c.groupe_id,
  case
    when c.frequence = 'TOTALITE' then c.loyer_mensuel * greatest(
      extract(year from age(c.date_fin, c.date_debut))::integer * 12
        + extract(month from age(c.date_fin, c.date_debut))::integer
        + case when extract(day from age(c.date_fin, c.date_debut)) > 0
          then 1 else 0 end,
      1
    )
    else coalesce(echeances.montant_total, 0)
  end::bigint as montant_total_attendu,
  coalesce(paiements.montant_verse, 0)::bigint as montant_verse,
  greatest(
    case
      when c.frequence = 'TOTALITE' then c.loyer_mensuel * greatest(
        extract(year from age(c.date_fin, c.date_debut))::integer * 12
          + extract(month from age(c.date_fin, c.date_debut))::integer
          + case when extract(day from age(c.date_fin, c.date_debut)) > 0
            then 1 else 0 end,
        1
      )
      else coalesce(echeances.montant_total, 0)
    end - coalesce(paiements.montant_verse, 0),
    0
  )::bigint as montant_restant,
  c.date_cloture
from public.immobilier_contrats c
left join lateral (
  select coalesce(sum(e.montant_attendu), 0)::bigint as montant_total
  from public.immobilier_echeances e
  where e.contrat_id = c.id
    and e.proprietaire_id = c.proprietaire_id
) echeances on true
left join lateral (
  select coalesce(
    sum(case p.sens when 'ENTREE' then p.montant else -p.montant end),
    0
  )::bigint as montant_verse
  from public.immobilier_echeances e
  join public.immobilier_paiements p
    on p.echeance_id = e.id
    and p.proprietaire_id = e.proprietaire_id
  where e.contrat_id = c.id
    and e.proprietaire_id = c.proprietaire_id
) paiements on true;

revoke all on public.immobilier_v_contrats_resume from public, anon;
grant select on public.immobilier_v_contrats_resume to authenticated;
notify pgrst, 'reload schema';
