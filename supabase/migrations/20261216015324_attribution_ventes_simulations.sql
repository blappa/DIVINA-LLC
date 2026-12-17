create table app_private.ventes_simulations (
  vente_id uuid primary key references public.ventes(id) on delete cascade,
  simulation_id uuid not null references public.simulations_objectif(id) on delete cascade
);
create index ventes_simulations_simulation_id_idx
  on app_private.ventes_simulations(simulation_id);
revoke all on app_private.ventes_simulations from public, anon, authenticated;

insert into app_private.ventes_simulations (vente_id, simulation_id)
select v.id, s.id
from public.ventes v
join app_private.ventes_groupes_simulation vg on vg.vente_id = v.id
join public.simulations_objectif s on s.groupe_id = vg.groupe_id
join public.simulations_objectif_lignes l
  on l.simulation_id = s.id and l.code = v.article_code
where s.annulee_le is null
  and v.created_at >= s.created_at
  and v.created_at >= (s.debut::timestamp at time zone 'Africa/Douala')
  and v.created_at < ((s.fin + 1)::timestamp at time zone 'Africa/Douala');

create or replace function app_private.enregistrer_groupe_vente_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  insert into app_private.ventes_groupes_simulation(vente_id, groupe_id)
  select new.id, coalesce(
    (select e.groupe_id from public.employes e where e.id = new.vendeuse_id),
    (select c.groupe_id from public.commandes_vente c where c.id = new.commande_vente_id)
  )
  on conflict (vente_id) do update set groupe_id = excluded.groupe_id;
  return new;
end
$function$;

create function app_private.attribuer_vente_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation_id uuid;
begin
  select s.id into strict v_simulation_id
  from app_private.ventes_groupes_simulation vg
  join public.simulations_objectif s on s.groupe_id = vg.groupe_id
  join public.simulations_objectif_lignes l
    on l.simulation_id = s.id and l.code = new.article_code
  where vg.vente_id = new.id and s.annulee_le is null
    and new.created_at >= s.created_at
    and new.created_at >= (s.debut::timestamp at time zone 'Africa/Douala')
    and new.created_at < ((s.fin + 1)::timestamp at time zone 'Africa/Douala')
  for share of s;
  insert into app_private.ventes_simulations (vente_id, simulation_id)
  values (new.id, v_simulation_id);
  return new;
exception when no_data_found then
  return new;
end
$function$;
revoke all on function app_private.attribuer_vente_simulation()
  from public, anon, authenticated;
create trigger z_attribuer_vente_simulation
after insert on public.ventes
for each row execute function app_private.attribuer_vente_simulation();

create function app_private.get_simulations_statuts_attribues()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query select precedent.valeur || jsonb_build_object(
    'ca_realise', ca.total,
    'verrouillee', exists (
      select 1 from public.commandes_fournisseurs b
      where b.simulation_id = s.id and b.statut <> 'ANNULEE' and b.payee
    ),
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end,
    'devises_achat', devises.valeurs
  )
  from app_private.get_simulations_statuts_controles()
    with ordinality as precedent(valeur, rang)
  join public.simulations_objectif s on s.id = (precedent.valeur ->> 'id')::uuid
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from app_private.ventes_simulations vs
    join public.ventes v on v.id = vs.vente_id
    where vs.simulation_id = s.id and s.annulee_le is null
      and v.annulee_le is null and v.created_at <= now()
  ) ca
  cross join lateral (
    select coalesce(
      jsonb_agg(distinct l.devise_achat_snapshot)
        filter (where l.devise_achat_snapshot in ('USD', 'FCFA')),
      '[]'::jsonb
    ) as valeurs
    from public.simulations_objectif_lignes l where l.simulation_id = s.id
  ) devises
  order by precedent.rang;
end
$function$;
revoke all on function app_private.get_simulations_statuts_attribues()
  from public, anon, authenticated;
grant execute on function app_private.get_simulations_statuts_attribues() to authenticated;

create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select * from app_private.get_simulations_statuts_attribues()
$function$;

notify pgrst, 'reload schema';