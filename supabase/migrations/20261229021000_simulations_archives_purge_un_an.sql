create or replace function app_private.verifier_suppression_simulation_objectif()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_total bigint := 0;
  v_dans_delai bigint := 0;
  v_finale boolean := false;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or (v_role is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501',
      message = 'Suppression de simulation non autorisée.';
  end if;

  if v_role = 'PROPRIETAIRE'
    and not app_private.groupe_visible(old.groupe_id) then
    raise exception using errcode = '42501',
      message = 'Simulation inaccessible.';
  end if;

  if old.archive_le is not null then
    if old.archive_le > now() - interval '1 year' then
      raise exception using errcode = '42501',
        message = 'Une archive de simulation peut être supprimée après un an.';
    end if;
    return old;
  end if;

  if v_role is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seules les archives âgées d’un an peuvent être supprimées par un administrateur.';
  end if;

  if old.annulee_le is null then
    if app_private.simulation_sans_commande(old.id) then
      select coalesce(sum(v.total), 0),
        coalesce(sum(v.total) filter (
          where v.created_at <
            ((old.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
        ), 0)
      into v_total, v_dans_delai
      from app_private.ventes_groupes_simulation vg
      join public.ventes v on v.id = vg.vente_id
      where vg.groupe_id = old.groupe_id
        and v.annulee_le is null
        and v.created_at >= greatest(
          old.debut::timestamp at time zone 'Africa/Douala', old.created_at
        )
        and v.created_at <= now();
    else
      select coalesce(sum(v.total), 0),
        coalesce(sum(v.total) filter (
          where v.created_at <
            ((old.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
        ), 0)
      into v_total, v_dans_delai
      from app_private.ventes_simulations vs
      join public.ventes v on v.id = vs.vente_id
      where vs.simulation_id = old.id
        and v.annulee_le is null
        and v.created_at <= now();
    end if;
    v_finale := v_dans_delai >= old.montant_cible
      or v_total >= old.montant_cible
      or (now() at time zone 'Africa/Douala')::date > old.fin;
  end if;

  if v_finale then
    raise exception using errcode = '42501',
      message = 'Une simulation réussie ou échouée doit être archivée avant toute suppression.';
  end if;
  return old;
end
$function$;
revoke all on function app_private.verifier_suppression_simulation_objectif()
  from public, anon, authenticated;

drop trigger if exists supprimer_simulation_archivee
  on public.simulations_objectif;
drop trigger if exists verifier_suppression_simulation_objectif
  on public.simulations_objectif;
create trigger verifier_suppression_simulation_objectif
before delete on public.simulations_objectif
for each row execute function app_private.verifier_suppression_simulation_objectif();

create or replace function public.archiver_simulation_objectif(
  p_simulation_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_groupe uuid;
  v_archive_le timestamptz;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or (v_role is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501',
      message = 'Archivage de simulation non autorisé.';
  end if;

  select s.groupe_id, s.archive_le
  into v_groupe, v_archive_le
  from public.simulations_objectif s
  where s.id = p_simulation_id
  for update;
  if not found or (v_role = 'PROPRIETAIRE'
      and not app_private.groupe_visible(v_groupe)) then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable ou inaccessible.';
  end if;
  if v_archive_le is not null then
    raise exception using errcode = '22023',
      message = 'Cette simulation est déjà archivée.';
  end if;

  update public.simulations_objectif
  set archive_le = now()
  where id = p_simulation_id;
end
$function$;
revoke all on function public.archiver_simulation_objectif(uuid)
  from public, anon;
grant execute on function public.archiver_simulation_objectif(uuid)
  to authenticated;

create or replace function public.supprimer_simulation_objectif(
  p_simulation_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_groupe uuid;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or (v_role is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501',
      message = 'Suppression de simulation non autorisée.';
  end if;

  select s.groupe_id into v_groupe
  from public.simulations_objectif s
  where s.id = p_simulation_id
  for update;
  if not found or (v_role = 'PROPRIETAIRE'
      and not app_private.groupe_visible(v_groupe)) then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable ou inaccessible.';
  end if;

  delete from public.simulations_objectif where id = p_simulation_id;
end
$function$;
revoke all on function public.supprimer_simulation_objectif(uuid)
  from public, anon;
grant execute on function public.supprimer_simulation_objectif(uuid)
  to authenticated;

notify pgrst, 'reload schema';
