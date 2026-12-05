-- Fonctions pour affichage du chiffre d'affaires par période

create or replace function public.get_ca_par_periode(
  p_type text, -- 'SEMAINE', 'MOIS', or period like '2026-12-01' to '2026-12-31'
  p_debut date default null,
  p_fin date default null
)
returns table (
  periode text,
  date_debut date,
  date_fin date,
  chiffre_affaires bigint
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_debut_calc date;
  v_fin_calc date;
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut voir les statistiques';
  end if;

  if p_type = 'SEMAINE' then
    v_debut_calc := coalesce(p_debut, (now()::date - ((now()::date)::integer % 7)));
    v_fin_calc := coalesce(p_fin, v_debut_calc + 6);
    
    return query
    with jours as (
      select (v_debut_calc + i)::date as jour
      from generate_series(0, (v_fin_calc - v_debut_calc)::integer) i
    )
    select 
      to_char(jour, 'Dy DD/MM')::text,
      jour::date,
      jour::date,
      coalesce(sum((cj.total)::bigint), 0)
    from jours j
    left join commandes_vente cj on date(cj.created_at at time zone 'UTC' at time zone 'Africa/Kinshasa') = j.jour
      and cj.validee = true
      and cj.is_delivery_fee = false
    group by jour
    order by jour;

  elsif p_type = 'MOIS' then
    v_debut_calc := coalesce(p_debut, date_trunc('month', now()::date)::date);
    v_fin_calc := coalesce(p_fin, (date_trunc('month', now()::date) + interval '1 month' - interval '1 day')::date);
    
    return query
    with jours as (
      select (v_debut_calc + i)::date as jour
      from generate_series(0, (v_fin_calc - v_debut_calc)::integer) i
    )
    select 
      to_char(jour, 'DD/MM')::text,
      jour::date,
      jour::date,
      coalesce(sum((cj.total)::bigint), 0)
    from jours j
    left join commandes_vente cj on date(cj.created_at at time zone 'UTC' at time zone 'Africa/Kinshasa') = j.jour
      and cj.validee = true
      and cj.is_delivery_fee = false
    group by jour
    order by jour;

  elsif p_type = 'PERIODE' and p_debut is not null and p_fin is not null then
    return query
    select 
      concat(to_char(p_debut, 'DD/MM'), ' - ', to_char(p_fin, 'DD/MM'))::text,
      p_debut::date,
      p_fin::date,
      coalesce(sum((cj.total)::bigint), 0)
    from commandes_vente cj
    where date(cj.created_at at time zone 'UTC' at time zone 'Africa/Kinshasa') >= p_debut
      and date(cj.created_at at time zone 'UTC' at time zone 'Africa/Kinshasa') <= p_fin
      and cj.validee = true
      and cj.is_delivery_fee = false;
  end if;
end;
$$;

revoke all on function public.get_ca_par_periode(text, date, date) from public, anon, authenticated;
grant execute on function public.get_ca_par_periode(text, date, date) to authenticated;
