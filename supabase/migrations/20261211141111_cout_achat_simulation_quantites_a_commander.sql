create function app_private.calculer_cout_ligne_simulation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  new.cout_total := new.prix_achat::bigint * new.a_commander;
  return new;
end
$function$;

revoke all on function app_private.calculer_cout_ligne_simulation()
  from public, anon, authenticated;

create trigger calculer_cout_ligne_simulation
before insert or update of prix_achat, a_commander, cout_total
on public.simulations_objectif_lignes
for each row execute function app_private.calculer_cout_ligne_simulation();

do $migration$
declare
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  lock table public.simulations_objectif, public.simulations_objectif_lignes
    in share row exclusive mode;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif_lignes
  set cout_total = prix_achat::bigint * a_commander
  where cout_total is distinct from prix_achat::bigint * a_commander;

  update public.simulations_objectif s
  set cout_achat_total = t.cout
  from (
    select l.simulation_id, sum(l.cout_total)::bigint as cout
    from public.simulations_objectif_lignes l
    group by l.simulation_id
  ) t
  where s.id = t.simulation_id and s.cout_achat_total is distinct from t.cout;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$migration$;

create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
  select to_jsonb(s) || jsonb_build_object(
    'ca_realise', ca.total,
    'cout_achat_total', achat.total_fcfa,
    'cout_achat_usd', achat.usd,
    'cout_achat_fcfa', achat.fcfa,
    'cout_achat_incomplet', achat.incomplet,
    'verrouillee', exists (
      select 1 from public.commandes_fournisseurs as c
      where c.simulation_id = s.id and c.statut <> 'ANNULEE'
        and (c.payee or c.verrouillage_anticipe)
    ),
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end
  )
  from public.simulations_objectif as s
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from public.ventes as v
    where v.annulee_le is null
      and v.created_at >= (s.debut::timestamp at time zone 'Africa/Douala')
      and v.created_at <= now()
  ) as ca
  cross join lateral (
    select
      coalesce(sum(l.a_commander::bigint * l.prix_achat), 0) as total_fcfa,
      coalesce(sum(l.a_commander * l.prix_achat_usd_snapshot) filter (
        where l.devise_achat_snapshot = 'USD'
          and l.prix_achat_usd_snapshot is not null
      ), 0) as usd,
      coalesce(sum(l.a_commander::bigint * l.prix_achat) filter (
        where l.devise_achat_snapshot = 'FCFA'
      ), 0) as fcfa,
      coalesce(bool_or(
        l.a_commander > 0 and
        (l.devise_achat_snapshot is null
          or l.devise_achat_snapshot not in ('FCFA', 'USD')
          or (l.devise_achat_snapshot = 'USD'
            and l.prix_achat_usd_snapshot is null))
      ), false) as incomplet
    from public.simulations_objectif_lignes as l where l.simulation_id = s.id
  ) as achat
  order by s.created_at desc;
end
$function$;

notify pgrst, 'reload schema';