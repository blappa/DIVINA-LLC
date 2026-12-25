alter function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  set schema app_private;
alter function app_private.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  rename to creer_bon_fournisseur_devise_interne;
revoke all on function app_private.creer_bon_fournisseur_devise_interne(uuid, date, jsonb, numeric)
  from public, anon, authenticated;

create function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb, p_taux_attendu numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_groupe uuid := nullif(
    pg_catalog.current_setting('app.groupe_bon_fournisseur', true), ''
  )::uuid;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or not exists (
      select 1 from public.employes e
      where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
    ) then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire actif';
  end if;
  perform app_private.verifier_groupe_operation_employe(v_employe);
  if v_groupe is not null then
    if app_private.mon_groupe() is not null
      and v_groupe is distinct from app_private.mon_groupe() then
      raise exception using errcode = '42501', message = 'Groupe non autorisé';
    end if;
    perform app_private.verifier_groupe_nouvelle_operation(v_groupe);
  end if;
  return app_private.creer_bon_fournisseur_devise_interne(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  to authenticated;

create or replace function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_locked boolean;
  v_group uuid;
  v_result jsonb;
  v_order_id uuid;
  v_context text := pg_catalog.current_setting('app.groupe_bon_fournisseur', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  select bon_commande_cree, groupe_id into v_locked, v_group
  from public.simulations_objectif where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation not found';
  end if;
  if app_private.mon_groupe() is not null
    and v_group is distinct from app_private.mon_groupe() then
    raise exception using errcode = '42501', message = 'Simulation is outside your group';
  end if;
  if v_locked then
    raise exception using errcode = '55000', message = 'A supplier order is already linked';
  end if;
  if v_group is null then
    raise exception using errcode = '23502', message = 'Assign a group to the simulation first';
  end if;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', v_group::text, true);
  v_result := app_private.creer_bon_fournisseur_devise_interne(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', coalesce(v_context, ''), true);
  v_order_id := (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs set simulation_id = p_simulation_id
  where id = v_order_id;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  return v_result;
end
$function$;
revoke all on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  to authenticated;
revoke all on function app_private.creer_bon_simulation_controle(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;