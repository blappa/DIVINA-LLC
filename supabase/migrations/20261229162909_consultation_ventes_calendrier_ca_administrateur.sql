create function public.consulter_ventes_calendrier_administrateur(
  p_groupe_id uuid, p_jour date, p_commande_id uuid default null
)
returns setof jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_debut timestamptz;
  v_fin timestamptz;
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or p_jour is null or not isfinite(p_jour) then
    raise exception using errcode = '22023', message = 'Groupe ou date invalide.';
  end if;
  v_debut := p_jour::timestamp at time zone 'Africa/Douala';
  v_fin := (p_jour + 1)::timestamp at time zone 'Africa/Douala';

  return query
  with commandes_du_jour as (
    select c.id
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and coalesce(c.cree_le, v.created_at) >= v_debut
      and coalesce(c.cree_le, v.created_at) < v_fin
    union
    select c.id
    from public.tresorerie_mouvements m
    join public.commandes_vente c on c.id = coalesce(m.commande_id, m.reference_vente_id)
    where m.groupe_id = p_groupe_id and m.source_transaction = 'COMMERCE'
      and m.type in ('VERSEMENT', 'RETRAIT')
      and coalesce(m.date_comptable, c.cree_le, m.created_at at time zone 'UTC') >= v_debut
      and coalesce(m.date_comptable, c.cree_le, m.created_at at time zone 'UTC') < v_fin
  )
  select jsonb_build_object(
    'id', c.id, 'reference', c.reference, 'client', c.client,
    'statut', c.statut, 'total', c.total
  ) || case when p_commande_id is not null then jsonb_build_object(
    'paiement', c.paiement, 'frais_livraison', c.frais_livraison,
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', l.code, 'produit', l.produit,
        'quantite', l.quantite, 'prix_unitaire', l.prix_unitaire, 'total', l.total
      ) order by l.produit, l.id)
      from public.commandes_vente_lignes l where l.commande_id = c.id
    ), '[]'::jsonb)
  ) else '{}'::jsonb end
  from commandes_du_jour j
  join public.commandes_vente c on c.id = j.id
  where c.groupe_id = p_groupe_id and (p_commande_id is null or c.id = p_commande_id)
  order by c.cree_le desc, c.id;
end
$function$;

revoke all on function public.consulter_ventes_calendrier_administrateur(uuid, date, uuid)
  from public, anon, authenticated;
grant execute on function public.consulter_ventes_calendrier_administrateur(uuid, date, uuid)
  to authenticated;
