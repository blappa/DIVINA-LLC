create or replace function public.get_frais_livraison_ventes_jour(
  p_debut timestamptz,
  p_fin timestamptz
)
returns bigint
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid;
  v_role text;
begin
  v_employe_id := public.current_employe_id();
  v_role := public.current_employe_role();

  if v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception 'Accès refusé au total des frais de livraison.'
      using errcode = '42501';
  end if;

  if p_debut is null
    or p_fin is null
    or p_fin <= p_debut
    or p_fin - p_debut > interval '26 hours' then
    raise exception 'La période demandée est invalide.'
      using errcode = '22023';
  end if;

  return (
    select coalesce(sum(c.frais_livraison), 0)::bigint
    from public.commandes_vente as c
    where c.statut = 'LIVREE'
      and c.livree_le >= p_debut
      and c.livree_le < p_fin
      and (
        v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        or (
          v_role = 'VENDEUR'
          and (
            c.cree_par = v_employe_id
            or c.assigne_a = v_employe_id
            or exists (
              select 1
              from public.commandes_vente_assignees as a
              where a.commande_id = c.id
                and a.employe_id = v_employe_id
            )
          )
        )
      )
  );
end;
$function$;

revoke all on function public.get_frais_livraison_ventes_jour(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.get_frais_livraison_ventes_jour(timestamptz, timestamptz)
  to authenticated;