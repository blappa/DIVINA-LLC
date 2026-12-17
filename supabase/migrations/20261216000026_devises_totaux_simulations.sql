create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select precedent.valeur || jsonb_build_object(
    'devises_achat', devises.valeurs
  )
  from app_private.get_simulations_statuts_controles()
    with ordinality as precedent(valeur, rang)
  cross join lateral (
    select coalesce(
      jsonb_agg(distinct l.devise_achat_snapshot)
        filter (where l.devise_achat_snapshot in ('USD', 'FCFA')),
      '[]'::jsonb
    ) as valeurs
    from public.simulations_objectif_lignes l
    where l.simulation_id = (precedent.valeur ->> 'id')::uuid
  ) devises
  order by precedent.rang
$function$;

notify pgrst, 'reload schema';