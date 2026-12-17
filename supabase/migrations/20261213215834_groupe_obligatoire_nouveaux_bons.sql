create or replace function app_private.synchroniser_groupe_bon_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  if tg_op = 'INSERT' and new.groupe_id is null then
    new.groupe_id := nullif(
      pg_catalog.current_setting('app.groupe_bon_fournisseur', true), ''
    )::uuid;
  end if;
  if new.simulation_id is not null then
    select s.groupe_id into v_groupe
    from public.simulations_objectif s where s.id = new.simulation_id;
    if not found or v_groupe is null then
      raise exception using errcode = '23502',
        message = 'La simulation doit avoir un groupe';
    end if;
    if new.groupe_id is null
      or (tg_op = 'UPDATE' and new.simulation_id is distinct from old.simulation_id) then
      new.groupe_id := v_groupe;
    elsif new.groupe_id is distinct from v_groupe then
      raise exception using errcode = '55000',
        message = 'Le groupe de ce bon est hérité de la simulation';
    end if;
  end if;
  if new.groupe_id is null
    and (tg_op = 'INSERT' or old.groupe_id is not null) then
    raise exception using errcode = '23502',
      message = 'Veuillez sélectionner un groupe pour cette commande.';
  end if;
  return new;
end
$function$;