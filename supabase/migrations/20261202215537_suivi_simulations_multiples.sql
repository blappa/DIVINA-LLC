alter table public.simulations_objectif add column fin_initiale date;

create or replace function public.verifier_simulation_non_verrouillee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_verrouille boolean;
begin
  if tg_table_name = 'simulations_objectif' then
    v_verrouille := old.bon_commande_cree;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - array['fin', 'fin_initiale', 'objectif_id']) =
      (to_jsonb(old) - array['fin', 'fin_initiale', 'objectif_id']) then
      return new;
    end if;
  else
    select s.bon_commande_cree into v_verrouille
    from public.simulations_objectif as s where s.id = old.simulation_id;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - 'par_semaine') = (to_jsonb(old) - 'par_semaine') then
      return new;
    end if;
  end if;
  if v_verrouille is true then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

update public.simulations_objectif set fin_initiale = fin;
alter table public.simulations_objectif alter column fin_initiale set not null;

create function app_private.initialiser_fin_simulation()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' then
    new.fin_initiale := new.fin;
  else
    new.fin_initiale := old.fin_initiale;
  end if;
  return new;
end
$function$;
revoke all on function app_private.initialiser_fin_simulation() from public, anon, authenticated;
create trigger initialiser_fin_simulation
  before insert or update on public.simulations_objectif
  for each row execute function app_private.initialiser_fin_simulation();

create or replace function public.creer_objectif_ca(
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text, p_suivre boolean
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_objectif public.objectifs_ca%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0
    or p_debut is null or p_fin is null or p_fin < p_debut
    or p_frequence is null or p_frequence not in ('QUOTIDIENNE', 'HEBDOMADAIRE') then
    raise exception using errcode = '22023', message = 'Objectif invalide';
  end if;
  insert into public.objectifs_ca(cree_par, montant_cible, debut, fin, frequence_notification, suivre)
  values (public.current_employe_id(), p_montant_cible, p_debut, p_fin, p_frequence, coalesce(p_suivre, true))
  returning * into v_objectif;
  return to_jsonb(v_objectif);
end
$function$;
revoke all on function public.creer_objectif_ca(integer, date, date, text, boolean)
  from public, anon, authenticated;
grant execute on function public.creer_objectif_ca(integer, date, date, text, boolean) to authenticated;

create function public.get_simulations_objectif_statuts()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
  select to_jsonb(s) || jsonb_build_object(
    'ca_realise', ca.total,
    'statut_calcul', case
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
  order by s.created_at desc;
end
$function$;
revoke all on function public.get_simulations_objectif_statuts() from public, anon, authenticated;
grant execute on function public.get_simulations_objectif_statuts() to authenticated;

create function public.prolonger_simulation_objectif(p_simulation_id uuid, p_fin date)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_statut text;
  v_objectif_id uuid;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_simulation from public.simulations_objectif where id = p_simulation_id for update;
  if v_simulation.id is null then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if p_fin is null or p_fin <= v_simulation.fin
    or p_fin <= (now() at time zone 'Africa/Douala')::date then
    raise exception using errcode = '22023', message = 'Choisissez une date après la fin actuelle et après aujourd’hui';
  end if;
  select valeur ->> 'statut_calcul' into v_statut
  from public.get_simulations_objectif_statuts() as valeur
  where valeur ->> 'id' = p_simulation_id::text;
  if v_statut not in ('ECHOUEE', 'REUSSIE', 'REUSSIE_EN_RETARD') then
    raise exception using errcode = '55000', message = 'La simulation doit être terminée ou l’objectif atteint pour être relancée';
  end if;
  v_objectif_id := v_simulation.objectif_id;
  if v_objectif_id is null then
    insert into public.objectifs_ca(cree_par, montant_cible, debut, fin, frequence_notification, suivre)
    values (public.current_employe_id(), v_simulation.montant_cible, v_simulation.debut, p_fin, 'QUOTIDIENNE', true)
    returning id into v_objectif_id;
  else
    update public.objectifs_ca set fin = p_fin, statut = 'ACTIF' where id = v_objectif_id;
  end if;
  update public.simulations_objectif set fin = p_fin, objectif_id = v_objectif_id
  where id = p_simulation_id;
  update public.simulations_objectif_lignes
  set par_semaine = round(quantite::numeric * 7 / (p_fin - v_simulation.debut + 1), 2)
  where simulation_id = p_simulation_id;
end
$function$;
revoke all on function public.prolonger_simulation_objectif(uuid, date) from public, anon, authenticated;
grant execute on function public.prolonger_simulation_objectif(uuid, date) to authenticated;